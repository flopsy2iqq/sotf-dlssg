#pragma once
// The camera of every DLSS frame, read on Unity's main thread.
//
// HDRP 14 builds a frame's DLSS pass in DLSSPass.InternalNVIDIARender(in
// Parameters, CameraResources, CommandBuffer), which has the HDCamera and
// runs once per DLSS camera and frame, just before the evaluate is recorded.
// (DLSSPass.Render, one level up, is inlined into its caller in the shipped
// game, so a hook there would never run.) The hook copies the matrices, the
// jitter and the clip planes into CameraRing, and calls the original.
//
// Every name is resolved and every signature and field type compared before
// anything is patched; a difference after a game update means no hook, no
// camera and so no DLSS-G, with the reason in the log.
#include <cstdint>
#include <string>

namespace sfg {

// Main thread, after Il2CppApi::Bind with the runtime ready. False with
// *error when a name, a type or the function's first bytes do not fit;
// nothing is patched then. A second call returns the first one's result.
bool InstallUnityCamera(std::string* error);
void RemoveUnityCamera();  // tests

// Why there is no camera record: "the camera hook is not installed: ...",
// "the camera hook has not run yet", or why the last camera was refused.
std::string CameraSourceProblem();
void SetCameraSourceProblem(const std::string& text);

// UnityEngine.Cursor.visible and Time.timeScale as CameraFlags
// (kCamCursorKnown, kCamCursorVisible, kCamPaused); 0 before InstallUnityCamera. Main thread.
uint32_t UnityStateFlags();

}  // namespace sfg
