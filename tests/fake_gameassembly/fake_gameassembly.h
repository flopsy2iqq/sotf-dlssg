#pragma once
// A stand-in for the game's GameAssembly.dll: the il2cpp_* functions the
// bridge uses (src/il2cpp_api.cpp), over a small made-up world with the
// classes it looks up. Nothing here is the game's code; the field offsets
// differ from the game's on purpose, because the bridge must ask for them.
//
// The test calls the functions of FakeGa to play the game: a frame's DLSS
// pass, the overlay interface pass, and the graphics settings page.
#include <cstdint>

struct FakeGaCamera {
    float view[16];
    float proj[16];
    float pos[3];
    float jitter[4];
    float zBuffer[4];
    int width;
    int height;
    bool firstFrame;
};

struct FakeGa {
    // Knobs. The bridge sees them at its next call.
    bool attached;            // il2cpp_thread_current
    const char* hide;         // no class, method, field or icall has this name
    const char* retype;       // the method or field of this name has another type
    bool cursorVisible;       // UnityEngine.Cursor.visible
    float timeScale;          // UnityEngine.Time.timeScale
    bool labelFights;         // a localisation component writes the DLSS row's name back
    bool throwInClone;        // Object.Instantiate throws
    bool localized;           // OpenPage: the dropdowns carry a component that translates their options
    bool upscalerOff;         // OpenPage: Dynamic Resolution is Off, so the game's DLSS row is greyed out

    // What ran.
    int dlssPasses;           // the original DLSS pass function
    int overlayPasses;
    int eventsRun;
    uint32_t overlayOrder;    // eventsRun when the overlay's own drawing ran
    int handles;              // live GC handles
    int clones;
    int gameSettingWrites;    // writes of the game's own DLSS setting

    void* (*NewCamera)(const FakeGaCamera* data);
    void (*SetCamera)(void* camera, const FakeGaCamera* data);
    void (*RunDlssPass)(void* camera);
    void (*RunOverlayPass)();
    void (*OpenPage)();       // a new page with a DLSS row among others
    void (*ClosePage)();      // destroys it, and everything below it
    void (*UpdatePage)();     // the page's per-frame function

    // The rows of the open page, in the order they are shown.
    int (*RowCount)();
    const char* (*RowName)(int row);
    const char* (*RowLabel)(int row);
    const char* (*RowOptions)(int row);  // joined with '|'
    int (*RowValue)(int row);
    const char* (*RowCaption)(int row);  // the chosen option as the player reads it
    bool (*RowActive)(int row);
    bool (*RowInteractable)(int row);    // false: greyed out, takes no input
    void (*Choose)(int row, int value);  // the player picks an option
};

using FakeGaGetFn = FakeGa* (*)();   // export "FakeGaGet"
