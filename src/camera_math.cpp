#include "camera_math.h"

#include <algorithm>
#include <cmath>

namespace sfg {

namespace {

float Dot(const float* a, const float* b) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; }

bool Unit(const float* v) {
    const float l = Dot(v, v);
    return std::isfinite(l) && std::fabs(l - 1.0f) < 0.01f;
}

bool Refuse(std::string* why, const char* text) {
    if (why) *why = text;
    return false;
}

}  // namespace

bool RecordFromHdCamera(const HdCameraRaw& raw, CameraRecord* out, std::string* why) {
    CameraRecord r;
    for (int i = 0; i < 3; ++i) {
        r.side[i] = raw.view[0 + 4 * i];
        r.up[i] = raw.view[1 + 4 * i];
        r.fwd[i] = -raw.view[2 + 4 * i];
        r.pos[i] = raw.pos[i];
        if (!std::isfinite(r.pos[i])) return Refuse(why, "the camera position is not a number");
    }
    if (!Unit(r.side) || !Unit(r.up) || !Unit(r.fwd) || std::fabs(Dot(r.side, r.up)) > 0.01f ||
        std::fabs(Dot(r.side, r.fwd)) > 0.01f || std::fabs(Dot(r.up, r.fwd)) > 0.01f)
        return Refuse(why, "the view matrix is not a rotation");
    const float m11 = std::fabs(raw.proj[1 + 4 * 1]);
    const float m32 = raw.proj[3 + 4 * 2];
    if (!std::isfinite(m11) || m11 < 0.05f || std::fabs(m32) < 0.5f)
        return Refuse(why, "the projection is not a perspective one");
    r.fovVDeg = 2.0f * std::atan(1.0f / m11) * 57.29577951308232f;
    const float z = raw.zBuffer[2];
    const float w = raw.zBuffer[3];
    if (!(w > 0.0f) || !(z > 0.0f) || !std::isfinite(z + w))
        return Refuse(why, "zBufferParams are not those of a reversed depth buffer");
    r.clipFar = 1.0f / w;
    r.clipNear = 1.0f / (z + w);
    if (raw.width <= 0 || raw.height <= 0) return Refuse(why, "the camera has no render size");
    r.renderW = static_cast<float>(raw.width);
    r.renderH = static_cast<float>(raw.height);
    r.jitterX = raw.jitter[0];
    r.jitterY = raw.jitter[1];
    if (raw.firstFrame) r.flags |= kCamJumped;
    *out = r;
    return true;
}

bool CameraJumped(const CameraRecord& prev, const CameraRecord& cur, double seconds) {
    const float d[3] = {cur.pos[0] - prev.pos[0], cur.pos[1] - prev.pos[1], cur.pos[2] - prev.pos[2]};
    const double dt = std::clamp(seconds, 0.0, 1.0);
    if (std::sqrt(static_cast<double>(Dot(d, d))) > 2.0 + 60.0 * dt) return true;
    if (Dot(prev.fwd, cur.fwd) < 0.5f || Dot(prev.up, cur.up) < 0.5f) return true;
    const float a = std::max(prev.fovVDeg, cur.fovVDeg);
    const float b = std::min(prev.fovVDeg, cur.fovVDeg);
    return b <= 0.0f || a / b > 1.15f;
}

}  // namespace sfg
