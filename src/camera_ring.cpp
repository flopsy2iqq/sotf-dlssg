#include "camera_ring.h"

#include <algorithm>
#include <cmath>

namespace sfg {

namespace {

bool SameMagnitude(float a, float b) { return std::fabs(std::fabs(a) - std::fabs(b)) <= CameraRing::kJitterTolerance; }

}  // namespace

CameraRing& CameraRing::Get() {
    static CameraRing instance;
    return instance;
}

void CameraRing::Push(CameraRecord record) {
    std::lock_guard<std::mutex> lock(mu_);
    record.id = ++pushed_;
    if (size_ == kCapacity) {
        std::copy(records_ + 1, records_ + kCapacity, records_);
        --size_;
        ++overflowed_;
    }
    records_[size_++] = record;
}

CameraMatch CameraRing::Take(float jitterX, float jitterY, CameraRecord* out) {
    std::lock_guard<std::mutex> lock(mu_);
    if (size_ == 0) return CameraMatch::None;
    size_t index = 0;
    CameraMatch match = CameraMatch::Oldest;
    // Without jitter every record of a frame without jitter looks alike.
    if (jitterX != 0.0f || jitterY != 0.0f) {
        for (size_t i = 0; i < size_; ++i) {
            if (SameMagnitude(records_[i].jitterX, jitterX) && SameMagnitude(records_[i].jitterY, jitterY)) {
                index = i;
                match = CameraMatch::ByJitter;
                break;
            }
        }
    }
    if (out) *out = records_[index];
    std::copy(records_ + index + 1, records_ + size_, records_);
    size_ -= index + 1;
    return match;
}

void CameraRing::Clear() {
    std::lock_guard<std::mutex> lock(mu_);
    size_ = 0;
}

size_t CameraRing::Size() const {
    std::lock_guard<std::mutex> lock(mu_);
    return size_;
}

uint64_t CameraRing::Pushed() const {
    std::lock_guard<std::mutex> lock(mu_);
    return pushed_;
}

uint64_t CameraRing::Overflowed() const {
    std::lock_guard<std::mutex> lock(mu_);
    return overflowed_;
}

const char* CameraMatchName(CameraMatch match) {
    switch (match) {
        case CameraMatch::None: return "none";
        case CameraMatch::ByJitter: return "by jitter";
        case CameraMatch::Oldest: return "oldest";
    }
    return "?";
}

}  // namespace sfg
