#pragma once

#include <xcb/xproto.h>

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <optional>
#include <span>
#include <string_view>
#include <vector>

namespace DesktopMate {
constexpr std::string_view TARGET = "steam_app_3301060";

inline bool sameAppID(std::string_view appID) {
    return std::ranges::equal(appID, TARGET, [](char actual, char expected) {
        return actual == expected || (actual >= 'A' && actual <= 'Z' && actual - 'A' + 'a' == expected);
    });
}

struct Bounds {
    int left;
    int top;
    int right;
    int bottom;
};

struct InputShape {
    xcb_window_t window;
    int width;
    int height;
    std::vector<xcb_rectangle_t> rects;
    std::chrono::steady_clock::time_point sampled;

    std::optional<Bounds> bounds() const {
        Bounds box{width, height, 0, 0};
        for (const auto& rect : rects) {
            if (rect.width == 0 || rect.height == 0)
                continue;
            box.left = std::min<int>(box.left, rect.x);
            box.top = std::min<int>(box.top, rect.y);
            box.right = std::max<int>(box.right, rect.x + rect.width);
            box.bottom = std::max<int>(box.bottom, rect.y + rect.height);
        }
        box.left = std::max(box.left, 0);
        box.top = std::max(box.top, 0);
        box.right = std::min(box.right, width);
        box.bottom = std::min(box.bottom, height);
        if (box.left >= box.right || box.top >= box.bottom)
            return {};
        return box;
    }

    bool accepts(double logicalX, double logicalY, double logicalWidth, double logicalHeight) const {
        if (logicalWidth <= 0 || logicalHeight <= 0 || rects.empty())
            return false;
        const double x = logicalX * width / logicalWidth;
        const double y = logicalY * height / logicalHeight;
        if (!(x >= 0 && x < width && y >= 0 && y < height))
            return false;
        return std::ranges::any_of(rects, [&](const auto& rect) {
            return x >= rect.x && x < rect.x + rect.width && y >= rect.y && y < rect.y + rect.height;
        });
    }
};

// X Shape returns disjoint rectangles. A full or nearly full mask cannot
// distinguish the mascot from its canvas, so leave the canvas inactive.
inline bool isUsefulMask(std::span<const xcb_rectangle_t> rects, int width, int height) {
    if (width <= 0 || height <= 0 || rects.empty())
        return false;
    int64_t covered = 0;
    for (const auto& rect : rects) {
        const auto left = std::clamp<int>(rect.x, 0, width);
        const auto top = std::clamp<int>(rect.y, 0, height);
        const auto right = std::clamp<int>(rect.x + rect.width, 0, width);
        const auto bottom = std::clamp<int>(rect.y + rect.height, 0, height);
        covered += int64_t{right - left} * (bottom - top);
    }
    return covered > 0 && covered * 4 < int64_t{width} * height * 3;
}
}
