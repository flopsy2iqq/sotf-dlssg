#pragma once
// Pure maths between HDRP's HDCamera and a CameraRecord.
//
// HDRP's conventions: matrices are column-major Matrix4x4 (m[row + 4 * col]);
// the view matrix maps Unity's left-handed, y-up world to a view space that
// looks along -z, so its rows are right, up and -forward; the projection is
// the GPU one: reversed Z, and y negated when it renders into a texture, so
// only the absolute value of m11 is used.
#include <string>

#include "camera_record.h"

namespace sfg {

// What the hook copies out of one HDCamera.
struct HdCameraRaw {
    float view[16] = {};     // mainViewConstants.viewMatrix
    float proj[16] = {};     // mainViewConstants.projMatrix
    float pos[3] = {};       // mainViewConstants.worldSpaceCameraPos
    float jitter[4] = {};    // taaJitter: xy in render pixels
    float zBuffer[4] = {};   // zBufferParams, reversed Z: (f/n - 1, 1, 1/n - 1/f, 1/f)
    int width = 0;           // actualWidth, actualHeight
    int height = 0;
    bool firstFrame = false; // isFirstFrame
};

// False with *why for anything that is not a perspective camera with finite,
// orthonormal axes and reversed Z.
bool RecordFromHdCamera(const HdCameraRaw& raw, CameraRecord* out, std::string* why);

// The picture of two frames in a row does not belong together: the camera
// moved more than 60 m/s plus 2 m, turned more than 60 degrees, or its field
// of view changed by more than 15%. seconds: the time between the two.
bool CameraJumped(const CameraRecord& prev, const CameraRecord& cur, double seconds);

}  // namespace sfg
