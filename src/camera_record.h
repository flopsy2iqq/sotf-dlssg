#pragma once
// One frame's camera as the main-thread hook reads it from HDRP's HDCamera
// (unity_camera.h) and the presenter turns it into Streamline's constants
// (frame_constants.h). Plain data: it crosses from Unity's main thread to its
// render thread through CameraRing.
#include <cstdint>

namespace sfg {

enum CameraFlags : uint32_t {
    kCamJumped = 1,         // camera cut, teleport or a new HDCamera: no history for this frame
    kCamPaused = 2,         // UnityEngine.Time.timeScale is 0
    kCamCursorVisible = 4,  // UnityEngine.Cursor.visible
    kCamCursorKnown = 8,    // kCamCursorVisible was read; without it only Windows' cursor tells
};

struct CameraRecord {
    uint64_t id = 0;       // CameraRing::Push counts it up from 1
    int64_t qpc = 0;       // QueryPerformanceCounter when it was read
    float pos[3] = {};     // camera position, world space, metres
    float fwd[3] = {};     // unit vectors in Unity's left-handed, y-up world
    float up[3] = {};
    float side[3] = {};    // the screen's right
    float fovVDeg = 0;     // vertical field of view, degrees
    float clipNear = 0;    // metres
    float clipFar = 0;
    float renderW = 0;     // HDCamera.actualWidth/actualHeight: the size the scene is rendered at
    float renderH = 0;
    float jitterX = 0;     // HDCamera.taaJitter.xy, render pixels, y up
    float jitterY = 0;
    uint32_t flags = 0;    // CameraFlags
};

}  // namespace sfg
