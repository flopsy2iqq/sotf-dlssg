#pragma once
// The diagnostic first run, sotf-dlssg.ini [debug] probe=1: writes what one
// short session of the game can answer into bridge.log, every line starting
// with "probe:". It only reads and logs. Each kind of line is written once
// per distinct text, and the whole probe stops after kMaxLines lines.
#include <windows.h>
#include <d3d11_4.h>
#include <dxgi1_6.h>
#include <wrl/client.h>

#include <cstdint>
#include <mutex>
#include <string>
#include <unordered_set>

#include "camera_ring.h"
#include "ngx_hook.h"

namespace sfg {

class Probe {
public:
    static constexpr unsigned kMaxLines = 600;
    static constexpr unsigned kMaxPerKind = 60;

    static Probe& Get();

    void Start();  // the loaded modules, in load order
    bool On() const { return on_; }

    // One line per distinct text of a kind ("menu", "il2cpp", ...).
    void Note(const char* kind, const std::string& text);

    void OnSwapChain(HWND hwnd, const DXGI_SWAP_CHAIN_DESC1& desc, const DXGI_SWAP_CHAIN_FULLSCREEN_DESC* fullscreen,
                     bool mainWindow, const std::string& decision);
    void OnCreate(uint64_t featureKey, const NgxCreateInfo& info);
    void OnEvaluate(const NgxEvaluateInputs& in, CameraMatch match, const CameraRecord& camera);
    // The capture slot's depth (R32_FLOAT): which side is nearer, at a few
    // evaluates, to check flip_inputs.
    void SampleDepth(ID3D11DeviceContext* ctx, ID3D11Texture2D* depth, uint32_t width, uint32_t height, bool flipped);
    // Every Present of the main window. cameraFlags: of the frame's record.
    void OnPresent(uint32_t evaluates, CameraMatch match, uint32_t cameraFlags, bool cursorShowing, bool hudless);
    void OnHudlessCheck(float differing, bool paused);

    unsigned Lines() const;
    void ResetForTest();

private:
    void Line(const char* fmt, ...);  // caller holds mu_

    mutable std::mutex mu_;
    bool on_ = false;
    unsigned lines_ = 0;
    std::unordered_set<std::string> seen_;
    // Presents since the last summary.
    uint64_t presents_ = 0, no_evaluate_ = 0, several_evaluates_ = 0, by_jitter_ = 0, oldest_ = 0, no_camera_ = 0,
             hudless_ = 0;
    uint64_t summary_at_ = 0;
    unsigned summaries_ = 0;
    int cursor_ = -1;
    uint32_t flags_ = 0xFFFFFFFFu;
    unsigned cursor_lines_ = 0;
    unsigned hudless_lines_ = 0;
    uint64_t evaluates_ = 0;
    uint64_t depth_samples_ = 0;
    unsigned depth_lines_ = 0;
    Microsoft::WRL::ComPtr<ID3D11Texture2D> depth_staging_;
    uint32_t depth_w_ = 0;
    bool depth_pending_ = false, depth_flipped_ = false;
};

}  // namespace sfg
