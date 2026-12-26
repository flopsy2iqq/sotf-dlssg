#include "probe.h"

#include <cstdarg>
#include <cstdio>
#include <vector>

#include "camera_record.h"
#include "diag_util.h"
#include "hudless.h"
#include "log.h"

namespace sfg {

namespace {

std::string TextureText(ID3D11Resource* resource) {
    if (!resource) return "none";
    Microsoft::WRL::ComPtr<ID3D11Texture2D> tex;
    if (FAILED(resource->QueryInterface(IID_PPV_ARGS(&tex)))) return "not a Texture2D";
    D3D11_TEXTURE2D_DESC d{};
    tex->GetDesc(&d);
    char buf[120];
    std::snprintf(buf, sizeof(buf), "%ux%u format %d, %u mips, %u slices, %u samples, bind 0x%X", d.Width, d.Height,
                  static_cast<int>(d.Format), d.MipLevels, d.ArraySize, d.SampleDesc.Count, d.BindFlags);
    return buf;
}

std::string Format(const char* fmt, ...) {
    char buf[700];
    va_list args;
    va_start(args, fmt);
    std::vsnprintf(buf, sizeof(buf), fmt, args);
    va_end(args);
    return buf;
}

}  // namespace

Probe& Probe::Get() {
    static Probe* probe = new Probe();  // hooks may outlive the statics
    return *probe;
}

void Probe::Line(const char* fmt, ...) {
    if (lines_ >= kMaxLines) return;
    char buf[800];
    va_list args;
    va_start(args, fmt);
    std::vsnprintf(buf, sizeof(buf), fmt, args);
    va_end(args);
    LOGI("probe: %s", buf);
    if (++lines_ == kMaxLines) LOGI("probe: %u lines written, the probe stops here", kMaxLines);
}

void Probe::Start() {
    std::lock_guard<std::mutex> lock(mu_);
    if (on_) return;
    on_ = true;
    Line("on; please play for a few minutes: main menu, a loaded game, the inventory, the settings, a cave or a scope");
    const std::vector<std::string> modules = NonWindowsModules();
    Line("%zu modules outside the Windows folder, in load order:", modules.size());
    unsigned n = 0;
    for (const std::string& m : modules)
        if (n++ < 80) Line("module %s", m.c_str());
}

void Probe::Note(const char* kind, const std::string& text) {
    std::lock_guard<std::mutex> lock(mu_);
    if (!on_ || lines_ >= kMaxLines) return;
    const std::string prefix = std::string(kind) + ": ";
    unsigned of_kind = 0;
    for (const std::string& s : seen_)
        if (s.compare(0, prefix.size(), prefix) == 0) ++of_kind;
    if (of_kind >= kMaxPerKind || !seen_.insert(prefix + text).second) return;
    Line("%s%s", prefix.c_str(), text.c_str());
}

void Probe::OnSwapChain(HWND hwnd, const DXGI_SWAP_CHAIN_DESC1& d, const DXGI_SWAP_CHAIN_FULLSCREEN_DESC* fs,
                        bool mainWindow, const std::string& decision) {
    RECT r{};
    GetClientRect(hwnd, &r);
    wchar_t cls[64] = {};
    GetClassNameW(hwnd, cls, 63);
    Note("swap chain",
         Format("%ux%u format %d, %u buffers, swap effect %d, usage 0x%X, flags 0x%X, %u samples, scaling %d, %s; "
                "window class '%ls' client %ldx%ld (%s); %s",
                d.Width, d.Height, static_cast<int>(d.Format), d.BufferCount, static_cast<int>(d.SwapEffect),
                d.BufferUsage, d.Flags, d.SampleDesc.Count, static_cast<int>(d.Scaling),
                fs ? (fs->Windowed ? "windowed" : "exclusive fullscreen") : "no fullscreen description", cls, r.right,
                r.bottom, mainWindow ? "the game window" : "another window", decision.c_str()));
}

void Probe::OnCreate(uint64_t, const NgxCreateInfo& i) {
    Note("dlss create", Format("render %ux%u, output %ux%u, flags 0x%X", i.width, i.height, i.outWidth, i.outHeight,
                               i.createFlags));
}

void Probe::OnEvaluate(const NgxEvaluateInputs& in, CameraMatch match, const CameraRecord& c) {
    if (!on_) return;
    ++evaluates_;
    Note("dlss evaluate",
         Format("subrect %ux%u, depth %s, motion vectors %s, MV scale %.2f, %.2f, flags 0x%X, reset %d", in.subrectW,
                in.subrectH, TextureText(in.depth).c_str(), TextureText(in.mvec).c_str(), in.mvScaleX, in.mvScaleY,
                in.createFlags, in.reset ? 1 : 0));
    // The first jitters next to the records they took.
    if (evaluates_ <= 24)
        Note("jitter", Format("evaluate %llu: NGX (%.5f, %.5f), camera %s (%.5f, %.5f) render %.0fx%.0f fov %.2f near "
                              "%.3f far %.0f flags %u",
                              static_cast<unsigned long long>(evaluates_), in.jitterX, in.jitterY,
                              CameraMatchName(match), c.jitterX, c.jitterY, c.renderW, c.renderH, c.fovVDeg,
                              c.clipNear, c.clipFar, c.flags));
}

void Probe::SampleDepth(ID3D11DeviceContext* ctx, ID3D11Texture2D* depth, uint32_t width, uint32_t height,
                        bool flipped) {
    if (!on_ || !ctx || !depth || depth_lines_ >= 12 || width < 8 || height < 8) return;
    std::lock_guard<std::mutex> lock(mu_);
    constexpr uint32_t kRows = 4;  // at 1/10, 2/10 from the top and from the bottom
    if (depth_pending_) {
        D3D11_MAPPED_SUBRESOURCE m{};
        if (FAILED(ctx->Map(depth_staging_.Get(), 0, D3D11_MAP_READ, D3D11_MAP_FLAG_DO_NOT_WAIT, &m))) return;
        double mean[kRows] = {};
        for (uint32_t r = 0; r < kRows; ++r) {
            const float* row = reinterpret_cast<const float*>(static_cast<const uint8_t*>(m.pData) + r * m.RowPitch);
            for (uint32_t x = 0; x < depth_w_; ++x) mean[r] += row[x];
            mean[r] /= depth_w_;
        }
        ctx->Unmap(depth_staging_.Get(), 0);
        depth_pending_ = false;
        ++depth_lines_;
        const double top = (mean[0] + mean[1]) / 2, bottom = (mean[2] + mean[3]) / 2;
        Line("depth handed to DLSS-G (flip_inputs=%d): mean of the upper rows %.6f, of the lower rows %.6f; %s "
             "(looking straight ahead outdoors the lower part must be nearer)",
             depth_flipped_ ? 1 : 0, top, bottom,
             top > bottom ? "the UPPER part is nearer" : top < bottom ? "the lower part is nearer" : "no difference");
        return;
    }
    if (depth_samples_++ % 600 != 300) return;
    if (!depth_staging_ || depth_w_ != width) {
        Microsoft::WRL::ComPtr<ID3D11Device> device;
        depth->GetDevice(&device);
        D3D11_TEXTURE2D_DESC d{};
        d.Width = width;
        d.Height = kRows;
        d.MipLevels = d.ArraySize = 1;
        d.Format = DXGI_FORMAT_R32_FLOAT;
        d.SampleDesc.Count = 1;
        d.Usage = D3D11_USAGE_STAGING;
        d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        if (FAILED(device->CreateTexture2D(&d, nullptr, depth_staging_.ReleaseAndGetAddressOf()))) return;
        depth_w_ = width;
    }
    const uint32_t rows[kRows] = {height / 10, height / 5, height - height / 5, height - height / 10};
    for (uint32_t r = 0; r < kRows; ++r) {
        const D3D11_BOX box{0, rows[r], 0, width, rows[r] + 1, 1};
        ctx->CopySubresourceRegion(depth_staging_.Get(), 0, 0, r, 0, depth, 0, &box);
    }
    depth_flipped_ = flipped;
    depth_pending_ = true;
}

void Probe::OnPresent(uint32_t evaluates, CameraMatch match, uint32_t cameraFlags, bool cursorShowing, bool hudless) {
    if (!on_) return;
    std::lock_guard<std::mutex> lock(mu_);
    ++presents_;
    if (evaluates == 0) ++no_evaluate_;
    if (evaluates > 1) ++several_evaluates_;
    if (evaluates && match == CameraMatch::ByJitter) ++by_jitter_;
    if (evaluates && match == CameraMatch::Oldest) ++oldest_;
    if (evaluates && match == CameraMatch::None) ++no_camera_;
    if (hudless) ++hudless_;
    const uint32_t state = cameraFlags & (kCamPaused | kCamCursorVisible);
    if ((cursor_ != static_cast<int>(cursorShowing) || flags_ != state) && cursor_lines_ < 80) {
        ++cursor_lines_;
        cursor_ = cursorShowing;
        flags_ = state;
        Line("cursor: Windows %s, Unity's Cursor.visible %d, time scale 0: %d%s", cursorShowing ? "shows it" : "hides it",
             (state & kCamCursorVisible) ? 1 : 0, (state & kCamPaused) ? 1 : 0,
             evaluates ? "" : " (no DLSS evaluate in this frame)");
    }
    const uint64_t now = GetTickCount64();
    if (!summary_at_) summary_at_ = now + 5000;
    if (now < summary_at_) return;
    // Every 5 s at first, then every 30 s.
    summary_at_ = now + (++summaries_ < 12 ? 5000 : 30000);
    const HudlessCounts h = TakeHudlessCounts();
    Line("presents %llu: no evaluate %llu, several %llu; camera by jitter %llu, oldest %llu, none %llu; picture "
         "without the interface %llu",
         static_cast<unsigned long long>(presents_), static_cast<unsigned long long>(no_evaluate_),
         static_cast<unsigned long long>(several_evaluates_), static_cast<unsigned long long>(by_jitter_),
         static_cast<unsigned long long>(oldest_), static_cast<unsigned long long>(no_camera_),
         static_cast<unsigned long long>(hudless_));
    // The way of the picture without the interface, so that a log without one
    // says where it ends.
    std::string way = Format("interface: last pass ran %llu (without commands %llu), events %llu (no presenter "
                                   "%llu), pictures %llu, before DLSS %llu, other target %llu, refused %llu",
                                   static_cast<unsigned long long>(h.passes), static_cast<unsigned long long>(h.noCommand),
                                   static_cast<unsigned long long>(h.events), static_cast<unsigned long long>(h.noSink),
                                   static_cast<unsigned long long>(h.pictures), static_cast<unsigned long long>(h.noFrame),
                                   static_cast<unsigned long long>(h.otherTarget),
                                   static_cast<unsigned long long>(h.refused));
    if (!h.why.empty()) way += "; last: " + h.why;
    Line("%s", way.c_str());
    presents_ = no_evaluate_ = several_evaluates_ = by_jitter_ = oldest_ = no_camera_ = hudless_ = 0;
}

void Probe::OnHudlessCheck(float differing, bool paused) {
    if (!on_) return;
    std::lock_guard<std::mutex> lock(mu_);
    if (++hudless_lines_ > 40) return;
    Line("hudless: %.1f%% of the sampled pixels differ from the presented frame%s", differing * 100.0f,
         paused ? " (a menu is open)" : "");
}

unsigned Probe::Lines() const {
    std::lock_guard<std::mutex> lock(mu_);
    return lines_;
}

void Probe::ResetForTest() {
    std::lock_guard<std::mutex> lock(mu_);
    on_ = false;
    lines_ = 0;
    seen_.clear();
    presents_ = 0;
    summary_at_ = 0;
    summaries_ = 0;
    cursor_ = -1;
    flags_ = 0xFFFFFFFFu;
    cursor_lines_ = hudless_lines_ = 0;
    evaluates_ = 0;
}

}  // namespace sfg
