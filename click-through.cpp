#include "input-shape.hpp"

#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/desktop/state/ViewHitTester.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>

#include <xcb/shape.h>
#include <xcb/xcbext.h>
#include <poll.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <limits>
#include <memory>
#include <mutex>
#include <span>
#include <stdexcept>
#include <string_view>
#include <thread>
#include <utility>
#include <vector>

using namespace std::chrono_literals;

namespace {
using HitTest = PHLWINDOW (*)(const Desktop::CViewHitTester*, const Vector2D&, uint16_t, PHLWINDOW, PHLWORKSPACE);
using DesktopMate::InputShape;
using DesktopMate::isUsefulMask;
using DesktopMate::sameAppID;

struct FreeReply {
    void operator()(void* ptr) const { std::free(ptr); }
};

template <typename Reply>
using XReply = std::unique_ptr<Reply, FreeReply>;

template <typename Reply>
XReply<Reply> readReply(xcb_connection_t* x11, unsigned sequence, std::stop_token stop) {
    const auto deadline = std::chrono::steady_clock::now() + 180ms;
    while (!stop.stop_requested() && std::chrono::steady_clock::now() < deadline) {
        xcb_generic_error_t* error = nullptr;
        void* response = nullptr;
        if (xcb_poll_for_reply(x11, sequence, &response, &error)) {
            std::free(error);
            return XReply<Reply>(static_cast<Reply*>(response));
        }
        if (xcb_connection_has_error(x11))
            break;
        pollfd socket{.fd = xcb_get_file_descriptor(x11), .events = POLLIN, .revents = 0};
        poll(&socket, 1, 15);
    }
    xcb_discard_reply(x11, sequence);
    return {};
}

std::span<const xcb_rectangle_t> rectangles(xcb_shape_get_rectangles_reply_t* reply) {
    if (!reply || reply->rectangles_len > 10'000 || reply->rectangles_len > reply->length / 2)
        return {};
    return {xcb_shape_get_rectangles_rectangles(reply), reply->rectangles_len};
}

class ShapeReader {
  public:
    ShapeReader() : m_thread([this](std::stop_token stop) { readShapes(stop); }) {}

    std::shared_ptr<const InputShape> shapeFor(xcb_window_t id) {
        if (m_id.load() != id) {
            std::lock_guard lock(m_mutex);
            m_id.store(id);
            m_wake.notify_one();
        }

        auto mask = latest();
        if (!mask || mask->window != id)
            return {};
        return mask;
    }

    std::shared_ptr<const InputShape> latest() const {
        auto mask = m_latest.load();
        if (!mask || std::chrono::steady_clock::now() - mask->sampled > 450ms)
            return {};
        return mask;
    }

  private:
    void readShapes(std::stop_token stop) {
        std::unique_ptr<xcb_connection_t, decltype(&xcb_disconnect)> x11(nullptr, xcb_disconnect);
        std::unique_lock lock(m_mutex);
        while (!stop.stop_requested()) {
            m_wake.wait(lock, stop, [&] { return m_id.load() != XCB_WINDOW_NONE; });
            if (stop.stop_requested())
                break;
            auto id = m_id.load();
            lock.unlock();

            // X11 round trips run on this worker, away from Hyprland's input loop.
            if (!x11)
                x11.reset(xcb_connect(nullptr, nullptr));
            if (x11 && !xcb_connection_has_error(x11.get()))
                updateShape(x11.get(), id, stop);
            else
                m_latest.store(nullptr);

            lock.lock();
            m_wake.wait_for(lock, stop, 70ms, [&] { return m_id.load() != id; });
        }
    }

    void updateShape(xcb_connection_t* x11, xcb_window_t id, std::stop_token stop) {
        const auto geometryRequest = xcb_get_geometry(x11, id);
        const auto inputRequest = xcb_shape_get_rectangles(x11, id, XCB_SHAPE_SK_INPUT);
        xcb_flush(x11);

        const auto geometry = readReply<xcb_get_geometry_reply_t>(x11, geometryRequest.sequence, stop);
        const auto input = readReply<xcb_shape_get_rectangles_reply_t>(x11, inputRequest.sequence, stop);
        if (!geometry) {
            m_latest.store(nullptr);
            m_id.compare_exchange_strong(id, XCB_WINDOW_NONE);
            return;
        }

        const auto width = geometry->width;
        const auto height = geometry->height;
        auto rects = rectangles(input.get());
        XReply<xcb_shape_get_rectangles_reply_t> clip;
        if (!rects.empty() && !isUsefulMask(rects, width, height)) {
            const auto clipRequest = xcb_shape_get_rectangles(x11, id, XCB_SHAPE_SK_CLIP);
            xcb_flush(x11);
            clip = readReply<xcb_shape_get_rectangles_reply_t>(x11, clipRequest.sequence, stop);
            rects = rectangles(clip.get());
        }

        if (m_id.load() != id)
            return;
        if (!isUsefulMask(rects, width, height)) {
            m_latest.store(nullptr);
            return;
        }

        m_latest.store(std::make_shared<InputShape>(
            InputShape{id, width, height, std::vector(rects.begin(), rects.end()), std::chrono::steady_clock::now()}));
    }

    std::atomic<xcb_window_t> m_id{XCB_WINDOW_NONE};
    std::atomic<std::shared_ptr<const InputShape>> m_latest;
    std::mutex m_mutex;
    std::condition_variable_any m_wake;
    std::jthread m_thread;
};

std::unique_ptr<ShapeReader> reader;
CFunctionHook* hitHook = nullptr;
SP<IPC::Socket1::SCommand> statusCommand;
HANDLE pluginHandle = nullptr;

bool isDesktopMate(const PHLWINDOW& window) {
    return window && window->backend().isX11() &&
           (sameAppID(window->metadata().appID()) || sameAppID(window->metadata().initialAppID()));
}

std::string reportGeometry() {
    const auto& windows = Desktop::windowState()->windows();
    const auto found = std::ranges::find_if(windows, [](const auto& window) {
        return isDesktopMate(window) && window->mapped() && window->isFloating();
    });
    if (found == windows.end())
        return "{}";

    const auto id = (*found)->backend().clientID().id;
    std::string mask = "null";
    if (id > 0 && id <= std::numeric_limits<xcb_window_t>::max()) {
        if (const auto shape = reader->shapeFor(static_cast<xcb_window_t>(id))) {
            if (const auto bounds = shape->bounds())
                mask = std::format("[{},{},{},{},{},{}]", bounds->left, bounds->top, bounds->right,
                                   bounds->bottom, shape->width, shape->height);
        }
    }
    const auto box = (*found)->getWindowMainSurfaceBox();
    return std::format(R"({{"address":"0x{:x}","monitor":{},"box":[{:.0f},{:.0f},{:.0f},{:.0f}],"mask":{}}})",
                       reinterpret_cast<uintptr_t>(found->get()), (*found)->monitorID(), box.x, box.y, box.w, box.h, mask);
}

PHLWINDOW windowAt(const Desktop::CViewHitTester* self, const Vector2D& position,
                   uint16_t properties, PHLWINDOW ignore, PHLWORKSPACE workspace) {
    const auto original = reinterpret_cast<HitTest>(hitHook->m_original);
    auto candidate = original(self, position, properties, ignore, workspace);
    if (!isDesktopMate(candidate))
        return candidate;

    const auto id = candidate->backend().clientID().id;
    const auto geometry = candidate->getWindowMainSurfaceBox();
    if (id > 0 && id <= std::numeric_limits<xcb_window_t>::max()) {
        auto shape = reader->shapeFor(static_cast<xcb_window_t>(id));
        if (shape && shape->accepts(position.x - geometry.x, position.y - geometry.y, geometry.w, geometry.h))
            return candidate;
    }

    auto underneath = original(self, position, properties, candidate, workspace);
    return underneath == ignore || underneath == candidate ? nullptr : underneath;
}
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    if (std::string_view(__hyprland_api_get_hash()) != __hyprland_api_get_client_hash())
        throw std::runtime_error("Compila el complemento para la versión de Hyprland que está ejecutándose.");

    const auto* display = std::getenv("DISPLAY");
    if (!display || display[0] != ':')
        throw std::runtime_error("Este complemento requiere una pantalla XWayland local.");

    const auto functions = HyprlandAPI::findFunctionsByName(handle, "windowAtInternal");
    const auto matchesSignature = [](const SFunctionMatch& entry) {
        return entry.demangled.starts_with("Desktop::CViewHitTester::windowAtInternal(") &&
               entry.demangled.ends_with(") const");
    };
    if (std::ranges::count_if(functions, matchesSignature) != 1)
        throw std::runtime_error("No encontré la función de Hyprland 0.57.2 que determina la ventana debajo del puntero.");

    pluginHandle = handle;
    reader = std::make_unique<ShapeReader>();
    const auto function = std::ranges::find_if(functions, matchesSignature);
    hitHook = HyprlandAPI::createFunctionHook(handle, function->address, reinterpret_cast<void*>(windowAt));
    if (!hitHook || !hitHook->hook()) {
        if (hitHook)
            HyprlandAPI::removeFunctionHook(handle, hitHook);
        hitHook = nullptr;
        reader.reset();
        throw std::runtime_error("No se pudo aplicar el complemento a Hyprland.");
    }
    statusCommand = HyprlandAPI::registerHyprCtlCommand(handle, {
        .name = "desktop-mate-region",
        .handler = [](const IPC::Socket1::SRequest& request) -> IPC::Socket1::SResponse {
            if (request.format == IPC::Socket1::FORMAT_JSON)
                return reportGeometry();
            if (const auto shape = reader->latest())
                return std::format("Zona de Desktop Mate activa: {} rectángulos sobre {} × {} px.",
                                   shape->rects.size(), shape->width, shape->height);
            return "Aún no hay una zona interactiva válida. Pasa el puntero por la mascota.";
        },
    });
    return {"desktop-mate-click-through", "Respeta la zona interactiva de Desktop Mate", "Codex", "0.2.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    if (hitHook)
        hitHook->unhook();
    hitHook = nullptr;
    if (statusCommand)
        HyprlandAPI::unregisterHyprCtlCommand(pluginHandle, statusCommand);
    statusCommand.reset();
    reader.reset();
}
