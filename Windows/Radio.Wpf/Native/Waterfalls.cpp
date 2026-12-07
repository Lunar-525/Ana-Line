#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <d2d1.h>
#include <dwrite.h>
#include <wrl/client.h>
#include <array>
#include <algorithm>
#include <cmath>
#include <cwchar>
#include <new>

using Microsoft::WRL::ComPtr;

namespace {
constexpr int width = 512;
constexpr int rows = 160;
constexpr UINT32 background = 0xff060d17;
constexpr wchar_t windowClass[] = L"AnaLine.Radio.Waterfalls";
using Tune = void (__cdecl *)(double);
struct Marker { double hz; UINT32 color; int label; };

struct History {
    std::array<UINT32, width * rows> pixels;
    ComPtr<ID2D1Bitmap> texture;
    int next = 0, uploaded = -1;
    double center = 0, rate = 0;
    float level = -120;

    History() { pixels.fill(background); }
    void clear() {
        pixels.fill(background);
        next = 0;
        uploaded = -1;
        center = rate = 0;
        level = -120;
    }

    void setBand(double nextCenter, double nextRate) {
        if (std::abs(center - nextCenter) <= 0.5 && std::abs(rate - nextRate) <= 0.5) return;
        const double oldLow = center - rate * 0.5;
        const double newLow = nextCenter - nextRate * 0.5;
        if (rate <= 0 || nextRate <= 0 || newLow + nextRate <= oldLow || newLow >= oldLow + rate) {
            clear();
        } else {
            // Keep overlapping history at the same absolute frequency when tuning.
            std::array<int, width> columns;
            for (int x = 0; x < width; x++) {
                const double relative = (newLow + (x + 0.5) * nextRate / width - oldLow) / rate;
                columns[x] = relative >= 0 && relative < 1 ? int(relative * width) : -1;
            }
            std::array<UINT32, width> previous;
            for (int y = 0; y < rows; y++) {
                auto* row = pixels.data() + y * width;
                std::copy_n(row, width, previous.data());
                for (int x = 0; x < width; x++)
                    row[x] = columns[x] >= 0 ? previous[columns[x]] : background;
            }
            uploaded = -1;
        }
        center = nextCenter;
        rate = nextRate;
    }
};

struct View {
    HWND window;
    Tune tune;
    History history;
    int slot;
    double zoom = 1, pan = 0;
    std::array<Marker, 24> markers{};
    int markerCount = 0;
    ComPtr<ID2D1Factory> factory;
    ComPtr<IDWriteFactory> write;
    ComPtr<IDWriteTextFormat> labels;
    ComPtr<ID2D1HwndRenderTarget> target;
    ComPtr<ID2D1SolidColorBrush> brush;
    bool hardware = true;
    float scale = 1;

    View(HWND window, Tune tune, int slot) : window(window), tune(tune), slot(slot) {}

    void resetTarget() {
        history.texture.Reset();
        brush.Reset();
        target.Reset();
    }

    HRESULT prepare(D2D1_SIZE_U size) {
        float dpi = GetDpiForWindow(window) / 96.0f;
        if (!labels || scale != dpi) {
            scale = dpi;
            if (!write) {
                auto hr = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                    reinterpret_cast<IUnknown**>(write.GetAddressOf()));
                if (FAILED(hr)) return hr;
            }
            labels.Reset();
            auto hr = write->CreateTextFormat(L"Segoe UI", nullptr, DWRITE_FONT_WEIGHT_NORMAL,
                DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, 12 * scale, L"", &labels);
            if (FAILED(hr)) return hr;
        }
        if (!factory) {
            auto hr = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, factory.GetAddressOf());
            if (FAILED(hr)) return hr;
        }
        if (target) {
            auto previous = target->GetPixelSize();
            if (previous.width == size.width && previous.height == size.height) return S_OK;
            HRESULT hr = target->Resize(size);
            if (SUCCEEDED(hr)) return hr;
            resetTarget();
        }
        auto props = D2D1::HwndRenderTargetProperties(window, size, D2D1_PRESENT_OPTIONS_IMMEDIATELY);
        auto render = D2D1::RenderTargetProperties(D2D1_RENDER_TARGET_TYPE_HARDWARE);
        HRESULT hr = factory->CreateHwndRenderTarget(render, props, &target);
        hardware = SUCCEEDED(hr);
        if (!hardware) {
            render.type = D2D1_RENDER_TARGET_TYPE_SOFTWARE;
            hr = factory->CreateHwndRenderTarget(render, props, &target);
            if (FAILED(hr)) return hr;
        }
        target->SetDpi(96, 96);
        hr = target->CreateSolidColorBrush(D2D1::ColorF(D2D1::ColorF::White), &brush);
        if (FAILED(hr)) resetTarget();
        return hr;
    }

    void text(const wchar_t* value, D2D1_RECT_F rect, UINT32 color) {
        brush->SetColor(D2D1::ColorF(color));
        target->DrawText(value, static_cast<UINT32>(wcslen(value)), labels.Get(), rect, brush.Get(),
            D2D1_DRAW_TEXT_OPTIONS_CLIP);
    }

    HRESULT drawHistory(D2D1_RECT_F outer) {
        auto& item = history;
        if (!item.texture) {
            const auto format = D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_IGNORE);
            const auto props = D2D1::BitmapProperties(format, 96, 96);
            const auto hr = target->CreateBitmap(D2D1::SizeU(width, rows), item.pixels.data(),
                width * sizeof(UINT32), props, &item.texture);
            if (FAILED(hr)) return hr;
            item.uploaded = item.next;
        } else if (item.uploaded != item.next) {
            D2D1_RECT_U row = D2D1::RectU(0, item.next, width, item.next + 1);
            HRESULT hr = item.uploaded == (item.next + 1) % rows
                ? item.texture->CopyFromMemory(&row, item.pixels.data() + item.next * width, width * sizeof(UINT32))
                : item.texture->CopyFromMemory(nullptr, item.pixels.data(), width * sizeof(UINT32));
            if (FAILED(hr)) return hr;
            item.uploaded = item.next;
        }
        brush->SetColor(D2D1::ColorF(0x111c29));
        target->FillRectangle(outer, brush.Get());
        auto plot = outer;
        plot.top += 17 * scale;
        plot.bottom -= 17 * scale;
        if (plot.bottom <= plot.top || plot.right <= plot.left) return S_OK;
        const float cut = plot.top + (plot.bottom - plot.top) * (rows - item.next) / rows;
        const double viewRate = item.rate / zoom;
        const double viewCenter = item.center + pan * (item.rate - viewRate) * 0.5;
        const double fraction = pan * (1 - 1 / zoom) * 0.5;
        const float left = float(width * (0.5 + fraction - 0.5 / zoom));
        const float right = float(width * (0.5 + fraction + 0.5 / zoom));
        target->DrawBitmap(item.texture.Get(), D2D1::RectF(plot.left, plot.top, plot.right, cut),
            1, D2D1_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR, D2D1::RectF(left, float(item.next), right, float(rows)));
        if (item.next > 0)
            target->DrawBitmap(item.texture.Get(), D2D1::RectF(plot.left, cut, plot.right, plot.bottom),
                1, D2D1_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR, D2D1::RectF(left, 0, right, float(item.next)));

        brush->SetColor(D2D1::ColorF(0x93cde1, 0.25f));
        for (int marker = 1; marker < 8; marker++) {
            float x = plot.left + (plot.right - plot.left) * marker / 8;
            target->DrawLine(D2D1::Point2F(x, plot.top), D2D1::Point2F(x, plot.bottom), brush.Get());
        }
        wchar_t title[64], axis[64];
        if (slot == 4) swprintf_s(title, L"SPECTRUM / WATERFALL");
        else swprintf_s(title, L"RF    %+.0f dB", item.level);
        if (item.rate > 0) swprintf_s(axis, L"%.3f MHz    %.0f kHz", viewCenter / 1e6, viewRate / 1000);
        else swprintf_s(axis, L"Awaiting RF");
        text(title, D2D1::RectF(outer.left + 7 * scale, outer.top + 3 * scale, outer.right, plot.top), slot == 4 ? 0xaedfee : 0xfcb25e);
        text(axis, D2D1::RectF(outer.left + 7 * scale, plot.bottom + scale, outer.right, outer.bottom), 0x94acbe);
        if (viewRate > 0) {
            const double lower = viewCenter - viewRate * 0.5;
            for (int i = 0; i < markerCount; i++) {
                const auto& marker = markers[i];
                const double rel = (marker.hz - lower) / viewRate;
                if (rel < 0 || rel > 1) continue;
                const float x = plot.left + float(rel) * (plot.right - plot.left);
                brush->SetColor(D2D1::ColorF(marker.color, 0.72f));
                target->DrawLine(D2D1::Point2F(x, plot.top + 15 * scale),
                    D2D1::Point2F(x, plot.bottom), brush.Get());
                wchar_t id[16];
                swprintf_s(id, marker.label > 0 ? L"T%02d" : L"J%d", std::abs(marker.label));
                if (x + 4 < plot.right)
                    text(id, D2D1::RectF(x + 2, plot.top, plot.right, plot.top + 16 * scale), marker.color);
            }
        }
        return S_OK;
    }

    int present() {
        RECT bounds{};
        GetClientRect(window, &bounds);
        if (bounds.right <= 0 || bounds.bottom <= 0) return 0;
        HRESULT hr = prepare(D2D1::SizeU(bounds.right, bounds.bottom));
        if (FAILED(hr)) return 0;
        if (target->CheckWindowState() & D2D1_WINDOW_STATE_OCCLUDED) return 3;
        target->BeginDraw();
        target->Clear(D2D1::ColorF(0x0a121c));
        hr = drawHistory(D2D1::RectF(0, 0, float(bounds.right), float(bounds.bottom)));
        HRESULT draw = target->EndDraw();
        if (FAILED(hr) || FAILED(draw)) {
            resetTarget();
            return 0;
        }
        return hardware ? 1 : 2;
    }
};

constexpr auto waterfallPalette() {
    // Same five stops as TVSpectrumHistory on macOS.
    constexpr float stops[5][3] = {
        {2, 4, 10}, {15, 36, 94}, {16, 150, 181}, {232, 198, 88}, {255, 255, 239}
    };
    std::array<UINT32, 256> palette{};
    for (int index = 0; index < 256; index++) {
        const float position = index * 4.0f / 255;
        const int lower = std::min(3, int(position));
        const float blend = position - lower;
        auto channel = [&](int component) {
            return static_cast<UINT32>(stops[lower][component] +
                blend * (stops[lower + 1][component] - stops[lower][component]));
        };
        palette[index] = 0xff000000u | channel(0) << 16 | channel(1) << 8 | channel(2);
    }
    return palette;
}

UINT32 color(float power) {
    static constexpr auto palette = waterfallPalette();
    const float index = std::isfinite(power) ? std::clamp((power + 100) * 2.55f, 0.0f, 255.0f) : 0;
    return palette[static_cast<int>(index)];
}

View* view(HWND window) { return reinterpret_cast<View*>(GetWindowLongPtrW(window, GWLP_USERDATA)); }

LRESULT CALLBACK windowProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam) {
    auto* panel = view(window);
    switch (message) {
    case WM_PAINT: {
        PAINTSTRUCT paint{};
        BeginPaint(window, &paint);
        if (panel) panel->present();
        EndPaint(window, &paint);
        return 0;
    }
    case WM_ERASEBKGND: return 1;
    case WM_LBUTTONDOWN:
        if (panel && panel->tune) {
            RECT bounds{};
            GetClientRect(window, &bounds);
            const auto& rf = panel->history;
            const int x = static_cast<short>(LOWORD(lParam)), y = static_cast<short>(HIWORD(lParam));
            if (rf.rate > 0 && bounds.right > 0 && x >= 0 && x < bounds.right &&
                y >= 17 * panel->scale && y < bounds.bottom - 17 * panel->scale) {
                const double span = rf.rate / panel->zoom;
                const double center = rf.center + panel->pan * (rf.rate - span) * 0.5;
                panel->tune(center + (double(x) / bounds.right - 0.5) * span);
            }
        }
        return 0;
    case WM_NCDESTROY:
        SetWindowLongPtrW(window, GWLP_USERDATA, 0);
        delete panel;
        break;
    }
    return DefWindowProcW(window, message, wParam, lParam);
}
}

extern "C" __declspec(dllexport) HWND RadioPlotCreate(HWND parent, Tune tune, int slot) {
    HINSTANCE module = GetModuleHandleW(nullptr);
    WNDCLASSW entry{};
    entry.lpfnWndProc = windowProc;
    entry.hInstance = module;
    entry.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    entry.lpszClassName = windowClass;
    if (!RegisterClassW(&entry) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return nullptr;
    HWND window = CreateWindowExW(0, windowClass, L"", WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS,
        0, 0, 1, 1, parent, nullptr, module, nullptr);
    if (!window) return nullptr;
    auto* panel = new (std::nothrow) View(window, tune, slot);
    if (!panel) { DestroyWindow(window); return nullptr; }
    SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(panel));
    return window;
}

extern "C" __declspec(dllexport) void RadioPlotPush(
    HWND window, const float* data, int bins, double center, double rate, float level) {
    auto* panel = view(window);
    if (!panel || !data || bins <= 0) return;
    auto& item = panel->history;
    item.setBand(center, rate);
    item.level = level;
    item.next = (item.next + rows - 1) % rows;
    auto* row = item.pixels.data() + item.next * width;
    for (int x = 0; x < width; x++) row[x] = color(data[x * bins / width]);
}

extern "C" __declspec(dllexport) int RadioPlotPresent(HWND window) {
    auto* panel = view(window);
    return panel ? panel->present() : 0;
}

extern "C" __declspec(dllexport) void RadioPlotClear(HWND window) {
    if (auto* panel = view(window)) {
        panel->history.clear();
        panel->present();
    }
}


extern "C" __declspec(dllexport) void RadioPlotViewport(HWND window, double zoom, double pan) {
    if (auto* panel = view(window)) {
        panel->zoom = std::clamp(zoom, 1.0, 8.0);
        panel->pan = std::clamp(pan, -1.0, 1.0);
    }
}

extern "C" __declspec(dllexport) void RadioPlotMarkers(HWND window, const Marker* markers, int count) {
    if (auto* panel = view(window)) {
        panel->markerCount = std::clamp(count, 0, int(panel->markers.size()));
        if (panel->markerCount > 0) std::copy_n(markers, panel->markerCount, panel->markers.begin());
    }
}
