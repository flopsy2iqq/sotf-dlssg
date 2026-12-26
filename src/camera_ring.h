#pragma once
// Hands camera records from Unity's main thread, where HDRP builds the frame,
// to its render thread, where the frame's DLSS evaluate runs one or more
// frames later. Both sides see the same jitter: HDRP passes the negated
// HDCamera.taaJitter to DLSS, so a record belongs to the evaluate whose
// Jitter.Offset has the same absolute values.
//
// A record is used at most once, and taking one drops it and everything
// older, so a matched record is always this frame's: there is no separate
// freshness test. Thread-safe; nothing blocks for longer than a copy.
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <string>

#include "camera_record.h"

namespace sfg {

enum class CameraMatch {
    None,      // no unused record: the hook is not installed, or did not run for this frame
    ByJitter,  // exactly one plausible record with the evaluate's jitter
    Oldest,    // the evaluate has no jitter (0, 0) or no record has its jitter: the oldest unused one
};

class CameraRing {
public:
    static constexpr size_t kCapacity = 8;
    // |a| - |b| of two equal jitters; HDRP's are Halton steps of about 0.01 px or more.
    static constexpr float kJitterTolerance = 1e-4f;

    static CameraRing& Get();

    // Main thread. A full ring drops its oldest record (the render thread is
    // behind, or DLSS stopped evaluating).
    void Push(CameraRecord record);

    // Render thread, for one evaluate. With several equal jitters the oldest
    // record wins (the sequence repeats after at least 8 frames).
    CameraMatch Take(float jitterX, float jitterY, CameraRecord* out);

    // A swap chain change or a long pause: nothing that is waiting belongs to
    // the next evaluate for sure.
    void Clear();

    size_t Size() const;
    uint64_t Pushed() const;       // records ever pushed; 0 means that the hook never ran
    uint64_t Overflowed() const;   // records dropped because the ring was full

private:
    mutable std::mutex mu_;
    CameraRecord records_[kCapacity];  // records_[0] is the oldest
    size_t size_ = 0;
    uint64_t pushed_ = 0;
    uint64_t overflowed_ = 0;
};

const char* CameraMatchName(CameraMatch match);  // "none", "by jitter", "oldest"

}  // namespace sfg
