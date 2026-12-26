#include "game_menu.h"

#include <windows.h>

#include <algorithm>
#include <cmath>
#include <cstdio>

#include "il2cpp_api.h"
#include "inline_hook.h"
#include "log.h"
#include "probe.h"

namespace sfg {

namespace {

// ---- The game's names, from its own metadata. Unity's and TextMesh Pro's
// are public API.
constexpr char kOptionsNs[] = "Sons.Gui.Options";
constexpr char kPage[] = "GraphicsOptionsGui";           // the graphics page
constexpr char kPageUpdate[] = "OnPostUpdate";           // void (): every frame while the page is open
constexpr char kPageOptions[] = "_menuOptions";          // List<MenuOptionGui>, in its base class OptionsGui
constexpr char kRow[] = "CustomMenuOptionGui";           // a row with a dropdown
constexpr char kRowRoot[] = "_optionGuiRoot";            // GameObject
constexpr char kRowDropdown[] = "_dropdown";             // Sons.UiElements.SonsDropdown : TMP_Dropdown
constexpr char kRowLabel[] = "_label";                   // TMP_Text
constexpr char kRowValues[] = "_valueOptions";           // List<string>: only its class is used
// The row to copy, best first.
constexpr const char* kRowsToCopy[] = {"DlssOptionGui", "DynamicResUpscaleOptionGui"};
// Unity's components that write the game's translated words into a row.
constexpr const char* kLocalizers[][2] = {{"UnityEngine.Localization.PropertyVariants", "GameObjectLocalizer"},
                                          {"UnityEngine.Localization.Components", "LocalizeStringEvent"}};

constexpr char kRowName[] = "FrameGenerationOptionGui (sotf-dlssg)";
constexpr unsigned kStatusEveryFrames = 15;
constexpr int kMaxFailures = 3;

struct Names {
    const Il2CppMethod* instantiate = nullptr;    // Object.Instantiate(Object, Transform)
    const Il2CppMethod* set_name = nullptr;
    const Il2CppMethod* go_transform = nullptr;
    const Il2CppMethod* go_set_active = nullptr;
    const Il2CppMethod* go_find = nullptr;        // GameObject.GetComponentInChildren(Type, bool)
    const Il2CppMethod* comp_transform = nullptr;
    const Il2CppMethod* comp_get = nullptr;       // Component.GetComponent(Type)
    const Il2CppMethod* tr_parent = nullptr;
    const Il2CppMethod* tr_index = nullptr;
    const Il2CppMethod* tr_set_index = nullptr;
    const Il2CppMethod* tr_child = nullptr;
    const Il2CppMethod* dd_clear = nullptr;
    const Il2CppMethod* dd_add = nullptr;         // AddOptions(List<string>)
    const Il2CppMethod* dd_value = nullptr;
    const Il2CppMethod* dd_set = nullptr;         // SetValueWithoutNotify(int)
    const Il2CppMethod* dd_refresh = nullptr;
    const Il2CppMethod* dd_caption = nullptr;     // get_captionText
    const Il2CppMethod* text_get = nullptr;
    const Il2CppMethod* text_set = nullptr;
    const Il2CppMethod* list_ctor = nullptr;
    const Il2CppMethod* list_add = nullptr;
    Il2CppClass* list = nullptr;                  // List<string>
    Il2CppClass* page = nullptr;
    // Optional: without it the copy of a greyed-out DLSS row stays grey.
    const Il2CppMethod* set_interactable = nullptr;  // Selectable.set_interactable(bool)
    // Optional: without them UpdateCaption still puts the words right.
    const Il2CppMethod* destroy = nullptr;        // Object.DestroyImmediate(Object)
    std::vector<Il2CppClass*> localizers;
    int page_options = -1;
    int row_root = -1, row_dropdown = -1, row_label = -1;
    int native_ptr = -1;                          // UnityEngine.Object.m_CachedPtr: 0 once destroyed
};

struct Row {
    ManagedRef source;    // the copied row's GameObject
    ManagedRef root;      // the copy
    ManagedRef dropdown;
    ManagedRef label;
    std::vector<std::string> options;
    int shown = -1;       // the index the bridge set, or saw last
    std::string text;
    unsigned frames = 0;
};

InlineHook* g_hook = nullptr;
bool g_installed = false;
Names g_names;
Row* g_row = nullptr;
int g_failures = 0;

using PageUpdateFn = void (*)(Il2CppObject* self, const void* method);

bool Alive(Il2CppObject* unityObject) {
    void* native = nullptr;
    return unityObject && SafeReadAt(unityObject, g_names.native_ptr, &native) && native;
}

// The bool and int arguments of il2cpp_runtime_invoke are passed by address.
bool FillDropdown(Il2CppObject* dropdown, const std::vector<std::string>& options, std::string* err) {
    const Il2CppApi& api = Il2CppApi::Get();
    Il2CppObject* list = api.NewObject(g_names.list);
    if (!list || !api.Invoke(g_names.list_ctor, list, {}, nullptr, err)) return false;
    for (const std::string& o : options)
        if (!api.Invoke(g_names.list_add, list, {api.NewString(o.c_str())}, nullptr, err)) return false;
    return api.Invoke(g_names.dd_clear, dropdown, {}, nullptr, err) &&
           api.Invoke(g_names.dd_add, dropdown, {list}, nullptr, err);
}

bool ShowIndex(Il2CppObject* dropdown, int index, std::string* err) {
    const Il2CppApi& api = Il2CppApi::Get();
    return api.Invoke(g_names.dd_set, dropdown, {&index}, nullptr, err) &&
           api.Invoke(g_names.dd_refresh, dropdown, {}, nullptr, err);
}

// The copied row brings the components that translate the DLSS row, and they
// would write the names of the DLSS modes over 2X, 3X and 4X.
void RemoveLocalizers(Il2CppObject* copy) {
    const Il2CppApi& api = Il2CppApi::Get();
    std::string ignored;
    for (Il2CppClass* cls : g_names.localizers) {
        for (int i = 0; i < 8; ++i) {
            bool inactiveToo = true;
            Il2CppObject* found = nullptr;
            if (!api.Invoke(g_names.go_find, copy, {api.TypeObject(cls), &inactiveToo}, &found, &ignored) ||
                !Alive(found) || !api.Invoke(g_names.destroy, nullptr, {found}, nullptr, &ignored))
                break;
        }
    }
}

// Writes the options again when the shown one is not the row's own: a
// translation that was already under way, or a change of the language.
bool UpdateCaption(Il2CppObject* dropdown, int value, std::string* err) {
    const Il2CppApi& api = Il2CppApi::Get();
    if (value < 0 || value >= static_cast<int>(g_row->options.size())) return true;
    Il2CppObject *caption = nullptr, *text = nullptr;
    if (!api.Invoke(g_names.dd_caption, dropdown, {}, &caption, err)) return false;
    if (!Alive(caption)) return true;
    if (!api.Invoke(g_names.text_get, caption, {}, &text, err)) return false;
    if (api.StringText(text) == g_row->options[static_cast<size_t>(value)]) return true;
    return FillDropdown(dropdown, g_row->options, err) && ShowIndex(dropdown, value, err);
}

// The row of the page to copy: its GameObject, dropdown and label.
bool FindRow(Il2CppObject* page, Il2CppObject** root, Il2CppObject** dropdown, Il2CppObject** label) {
    const Il2CppApi& api = Il2CppApi::Get();
    Il2CppObject* list = nullptr;
    if (!SafeReadAt(page, g_names.page_options, &list) || !list) return false;
    const std::vector<Il2CppObject*> options = api.ListItems(list);
    for (const char* wanted : kRowsToCopy) {
        for (Il2CppObject* option : options) {
            if (!option || api.ClassName(api.ClassOf(option)) != wanted) continue;
            if (SafeReadAt(option, g_names.row_root, root) && SafeReadAt(option, g_names.row_dropdown, dropdown) &&
                SafeReadAt(option, g_names.row_label, label) && Alive(*root) && Alive(*dropdown) && Alive(*label))
                return true;
        }
    }
    return false;
}

// Instantiate copies the hierarchy, so the copy's label sits at the end of
// the same child indices.
Il2CppObject* SameChild(Il2CppObject* rootTransform, Il2CppObject* childTransform, Il2CppObject* copyTransform,
                        std::string* err) {
    const Il2CppApi& api = Il2CppApi::Get();
    std::vector<int> path;
    Il2CppObject* t = childTransform;
    while (t && t != rootTransform && path.size() < 16) {
        int index = 0;
        if (!api.InvokeValue(g_names.tr_index, t, {}, &index, sizeof(index), err)) return nullptr;
        path.push_back(index);
        if (!api.Invoke(g_names.tr_parent, t, {}, &t, err)) return nullptr;
    }
    if (t != rootTransform) {
        *err = "the row's label is not below its root";
        return nullptr;
    }
    Il2CppObject* c = copyTransform;
    for (auto i = path.rbegin(); i != path.rend() && c; ++i)
        if (!api.Invoke(g_names.tr_child, c, {&*i}, &c, err)) return nullptr;
    return c;
}

bool CreateRow(Il2CppObject* page, std::string* err) {
    const Il2CppApi& api = Il2CppApi::Get();
    Il2CppObject *root = nullptr, *dropdown = nullptr, *label = nullptr;
    if (!FindRow(page, &root, &dropdown, &label)) {
        *err = "the page has no DLSS row to copy";
        return false;
    }
    Il2CppObject *rootT = nullptr, *parentT = nullptr, *labelT = nullptr, *copy = nullptr, *copyT = nullptr;
    if (!api.Invoke(g_names.go_transform, root, {}, &rootT, err) ||
        !api.Invoke(g_names.tr_parent, rootT, {}, &parentT, err) ||
        !api.Invoke(g_names.comp_transform, label, {}, &labelT, err))
        return false;
    if (!parentT) {
        *err = "the DLSS row has no parent";
        return false;
    }
    if (!api.Invoke(g_names.instantiate, nullptr, {root, parentT}, &copy, err) || !copy) return false;
    // From here on a failure must not leave a second DLSS row on the page.
    bool on = false;
    const auto fail = [&]() {
        std::string ignored;
        api.Invoke(g_names.go_set_active, copy, {&on}, nullptr, &ignored);
        return false;
    };
    int index = 0;
    Il2CppObject* copyDropdown = nullptr;
    bool inactiveToo = true;
    if (!api.Invoke(g_names.set_name, copy, {api.NewString(kRowName)}, nullptr, err) ||
        !api.Invoke(g_names.go_transform, copy, {}, &copyT, err) ||
        !api.InvokeValue(g_names.tr_index, rootT, {}, &index, sizeof(index), err))
        return fail();
    ++index;
    if (!api.Invoke(g_names.tr_set_index, copyT, {&index}, nullptr, err) ||
        !api.Invoke(g_names.go_find, copy, {api.TypeObject(api.ClassOf(dropdown)), &inactiveToo}, &copyDropdown, err))
        return fail();
    Il2CppObject* copyLabelT = SameChild(rootT, labelT, copyT, err);
    if (!copyLabelT) return fail();
    Il2CppObject* copyLabel = nullptr;
    if (!api.Invoke(g_names.comp_get, copyLabelT, {api.TypeObject(api.ClassOf(label))}, &copyLabel, err)) return fail();
    if (!Alive(copyDropdown) || !Alive(copyLabel)) {
        *err = "the copied row has no dropdown or no label";
        return fail();
    }
    RemoveLocalizers(copy);
    // The game greys its DLSS row out while Dynamic Resolution is not DLSS, and
    // the copy is not on the game's list of rows that it enables again later.
    std::string ignored;
    bool yes = true;
    if (g_names.set_interactable) api.Invoke(g_names.set_interactable, copyDropdown, {&yes}, nullptr, &ignored);
    const FgStatus status = FgShared::Get().Status();
    const std::vector<std::string> options = MenuOptions(status);
    const int shown = MenuIndex(status);
    const std::string text = MenuLabel(status);
    if (!FillDropdown(copyDropdown, options, err) || !ShowIndex(copyDropdown, shown, err) ||
        !api.Invoke(g_names.text_set, copyLabel, {api.NewString(text.c_str())}, nullptr, err))
        return fail();
    on = true;
    if (!api.Invoke(g_names.go_set_active, copy, {&on}, nullptr, err)) return false;
    g_row->source.Set(root);
    g_row->root.Set(copy);
    g_row->dropdown.Set(copyDropdown);
    g_row->label.Set(copyLabel);
    g_row->options = options;
    g_row->shown = shown;
    g_row->text = text;
    g_row->frames = 0;
    LOGI("menu: the Frame Generation row was added below the game's DLSS row (position %d)", index);
    return true;
}

bool UpdateRow(std::string* err) {
    const Il2CppApi& api = Il2CppApi::Get();
    Il2CppObject* dropdown = g_row->dropdown.Get();
    Il2CppObject* label = g_row->label.Get();
    int value = 0;
    if (!api.InvokeValue(g_names.dd_value, dropdown, {}, &value, sizeof(value), err) ||
        !UpdateCaption(dropdown, value, err))
        return false;
    if (value != g_row->shown && value >= 0 && value < static_cast<int>(g_row->options.size())) {
        g_row->shown = value;
        g_row->frames = 0;
        LOGI("menu: Frame Generation set to %s", g_row->options[static_cast<size_t>(value)].c_str());
        FgShared::Get().Request(MenuChoice(value), true);
        return true;
    }
    if (++g_row->frames < kStatusEveryFrames) return true;
    g_row->frames = 0;
    const FgStatus status = FgShared::Get().Status();
    const std::vector<std::string> options = MenuOptions(status);
    const int index = MenuIndex(status);
    if (options != g_row->options) {
        if (!FillDropdown(dropdown, options, err)) return false;
        g_row->options = options;
        g_row->shown = -1;
    }
    if (index != g_row->shown) {
        if (!ShowIndex(dropdown, index, err)) return false;
        g_row->shown = index;
    }
    // Compared with what the label holds: a localisation component in the
    // copied row may write the DLSS row's name back.
    const std::string text = MenuLabel(status);
    Il2CppObject* current = nullptr;
    if (!api.Invoke(g_names.text_get, label, {}, &current, err)) return false;
    if (api.StringText(current) != text)
        return api.Invoke(g_names.text_set, label, {api.NewString(text.c_str())}, nullptr, err);
    return true;
}

void OnPageUpdate(Il2CppObject* page) {
    if (g_failures >= kMaxFailures || !page || !Il2CppApi::Get().IsA(page, g_names.page)) return;
    std::string err;
    bool ok = true;
    if (Alive(g_row->root.Get()) && Alive(g_row->dropdown.Get()) && Alive(g_row->label.Get())) {
        ok = UpdateRow(&err);
    } else {
        ok = CreateRow(page, &err);
    }
    if (ok) return;
    ++g_failures;
    LOGW("menu: %s%s", err.c_str(),
         g_failures >= kMaxFailures ? "; no Frame Generation row in this session, use the hotkey or sotf-dlssg.ini" : "");
    Probe::Get().Note("menu", err);
}

void DetourPageUpdate(Il2CppObject* self, const void* method) {
    reinterpret_cast<PageUpdateFn>(g_hook->Original())(self, method);
    try {
        OnPageUpdate(self);
    } catch (...) {
    }
}

bool Resolve(void** target, std::string* error) {
    const Il2CppApi& api = Il2CppApi::Get();
    Names n;
    const auto cls = [&](const char* ns, const char* name) { return api.FindClass(ns, name, nullptr, error); };
    const auto method = [&](Il2CppClass* c, const char* name, std::vector<const char*> params, const char* returns,
                            const Il2CppMethod** out) {
        MethodSpec spec;
        spec.name = name;
        spec.params = std::move(params);
        spec.returns = returns;
        *out = c ? api.FindMethod(c, spec, error) : nullptr;
        return *out != nullptr;
    };
    const auto field = [&](Il2CppClass* c, const char* name, const char* type, int* out) {
        *out = c ? api.FieldOffset(c, name, type, error) : -1;
        return *out >= 0;
    };
    n.page = cls(kOptionsNs, kPage);
    Il2CppClass* row = n.page ? cls(kOptionsNs, kRow) : nullptr;
    if (!row) return false;
    const Il2CppMethod* update = nullptr;
    if (!method(n.page, kPageUpdate, {}, "System.Void", &update) || !(*target = api.MethodCode(update, error)) ||
        !field(n.page, kPageOptions, nullptr, &n.page_options) ||
        !field(row, kRowRoot, "UnityEngine.GameObject", &n.row_root) ||
        !field(row, kRowDropdown, nullptr, &n.row_dropdown) || !field(row, kRowLabel, "TMPro.TMP_Text", &n.row_label))
        return false;
    n.list = api.FieldClass(row, kRowValues);
    Il2CppClass* object = cls("UnityEngine", "Object");
    Il2CppClass* go = object ? cls("UnityEngine", "GameObject") : nullptr;
    Il2CppClass* component = go ? cls("UnityEngine", "Component") : nullptr;
    Il2CppClass* transform = component ? cls("UnityEngine", "Transform") : nullptr;
    Il2CppClass* dropdown = transform ? cls("TMPro", "TMP_Dropdown") : nullptr;
    Il2CppClass* text = dropdown ? cls("TMPro", "TMP_Text") : nullptr;
    if (!text) return false;
    if (!field(object, "m_CachedPtr", "System.IntPtr", &n.native_ptr) ||
        !method(n.list, ".ctor", {}, "System.Void", &n.list_ctor) ||
        !method(n.list, "Add", {"System.String"}, "System.Void", &n.list_add) ||
        !method(object, "Instantiate", {"UnityEngine.Object", "UnityEngine.Transform"}, "UnityEngine.Object",
                &n.instantiate) ||
        !method(object, "set_name", {"System.String"}, "System.Void", &n.set_name) ||
        !method(go, "get_transform", {}, "UnityEngine.Transform", &n.go_transform) ||
        !method(go, "SetActive", {"System.Boolean"}, "System.Void", &n.go_set_active) ||
        !method(go, "GetComponentInChildren", {"System.Type", "System.Boolean"}, "UnityEngine.Component", &n.go_find) ||
        !method(component, "get_transform", {}, "UnityEngine.Transform", &n.comp_transform) ||
        !method(component, "GetComponent", {"System.Type"}, "UnityEngine.Component", &n.comp_get) ||
        !method(transform, "get_parent", {}, "UnityEngine.Transform", &n.tr_parent) ||
        !method(transform, "GetSiblingIndex", {}, "System.Int32", &n.tr_index) ||
        !method(transform, "SetSiblingIndex", {"System.Int32"}, "System.Void", &n.tr_set_index) ||
        !method(transform, "GetChild", {"System.Int32"}, "UnityEngine.Transform", &n.tr_child) ||
        !method(dropdown, "ClearOptions", {}, "System.Void", &n.dd_clear) ||
        !method(dropdown, "AddOptions", {"System.Collections.Generic.List<System.String>"}, "System.Void", &n.dd_add) ||
        !method(dropdown, "get_value", {}, "System.Int32", &n.dd_value) ||
        !method(dropdown, "SetValueWithoutNotify", {"System.Int32"}, "System.Void", &n.dd_set) ||
        !method(dropdown, "RefreshShownValue", {}, "System.Void", &n.dd_refresh) ||
        !method(dropdown, "get_captionText", {}, "TMPro.TMP_Text", &n.dd_caption) ||
        !method(text, "get_text", {}, "System.String", &n.text_get) ||
        !method(text, "set_text", {"System.String"}, "System.Void", &n.text_set))
        return false;
    std::string ignored;
    MethodSpec interactable;
    interactable.name = "set_interactable";
    interactable.params = {"System.Boolean"};
    interactable.returns = "System.Void";
    if (Il2CppClass* selectable = api.FindClass("UnityEngine.UI", "Selectable", nullptr, &ignored))
        n.set_interactable = api.FindMethod(selectable, interactable, &ignored);
    MethodSpec destroy;
    destroy.name = "DestroyImmediate";
    destroy.params = {"UnityEngine.Object"};
    destroy.returns = "System.Void";
    n.destroy = api.FindMethod(object, destroy, &ignored);
    for (const auto& name : kLocalizers)
        if (Il2CppClass* c = n.destroy ? api.FindClass(name[0], name[1], nullptr, &ignored) : nullptr)
            n.localizers.push_back(c);
    g_names = n;
    return true;
}

}  // namespace

bool InstallGameMenu(std::string* error) {
    if (g_installed) return true;
    void* target = nullptr;
    if (!Resolve(&target, error)) return false;
    if (!g_row) g_row = new Row();
    if (!g_hook) g_hook = new InlineHook();  // neither is ever destroyed
    g_failures = 0;
    g_installed = g_hook->Install(target, reinterpret_cast<void*>(&DetourPageUpdate), error);
    if (g_installed)
        LOGI("menu: %s.%s hooked at GameAssembly.dll+0x%llX", kPage, kPageUpdate,
             static_cast<unsigned long long>(static_cast<uint8_t*>(target) -
                                             reinterpret_cast<uint8_t*>(Il2CppApi::Get().Module())));
    return g_installed;
}

void RemoveGameMenu() {
    if (g_hook) g_hook->Remove();
    delete g_row;  // frees the handles while the runtime is still bound
    g_row = nullptr;
    g_installed = false;
}

std::vector<std::string> MenuOptions(const FgStatus& s) {
    std::vector<std::string> options{"Off"};
    if (s.availability == FgAvailability::PassThrough || s.availability == FgAvailability::ProxyNoFg) return options;
    // Until Streamline was asked, the configured multiplier is on offer.
    const unsigned max = std::clamp(s.multMax ? s.multMax : s.multRequested, 2u, 4u);
    for (unsigned m = 2; m <= max; ++m) options.push_back(std::to_string(m) + "X");
    return options;
}

int MenuIndex(const FgStatus& s) {
    const int last = static_cast<int>(MenuOptions(s).size()) - 1;
    const unsigned choice = FgChoiceOf(s);
    return choice == kFgChoiceOff ? 0 : std::min(static_cast<int>(choice) - 1, last);
}

int MenuChoice(int index) { return index <= 0 ? static_cast<int>(kFgChoiceOff) : index + 1; }

std::string MenuLabel(const FgStatus& s) {
    std::string line;
    char buf[96];
    if (s.menuPaused && s.fgUserOn) {
        line = "on, waits while a menu is open";
        if (s.baseFps > 0) {
            std::snprintf(buf, sizeof(buf), "; before it %uX: %.0f to %.0f fps", s.multUsed,
                          static_cast<double>(s.baseFps), static_cast<double>(s.presentedFps));
            line += buf;
        }
    } else if (s.fgOn && s.fgPaused) {
        line = "on, waiting for the game window";
    } else if (s.fgOn) {
        std::snprintf(buf, sizeof(buf), "on, %uX: %.0f to %.0f fps", s.multUsed, static_cast<double>(s.baseFps),
                      static_cast<double>(s.presentedFps));
        line = s.baseFps > 0 ? buf : "on";
    } else if (s.availability != FgAvailability::Available && !s.stateReason.empty()) {
        line = s.stateReason;
    } else {
        line = "off: " + s.reason;
    }
    if ((s.fgOn || s.menuPaused) && !s.note.empty()) line += "; " + s.note;
    constexpr size_t kMax = 110;
    if (line.size() > kMax) line = line.substr(0, kMax - 3) + "...";
    // No accidental rich text tags.
    std::replace(line.begin(), line.end(), '<', '(');
    std::replace(line.begin(), line.end(), '>', ')');
    return "Frame Generation\n<size=55%>" + line + "</size>";
}

}  // namespace sfg
