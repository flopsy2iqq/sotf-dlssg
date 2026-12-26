#include "fake_gameassembly.h"

#include <windows.h>

#include <cstddef>
#include <cstring>
#include <deque>
#include <functional>
#include <set>
#include <string>
#include <vector>

#define EXPORT extern "C" __declspec(dllexport)

namespace {

struct Class;
struct Type {
    std::string name;
    Class* cls = nullptr;
};
struct Method;
using Invoker = std::function<struct Object*(void* self, void** args)>;
struct Method {
    void* code = nullptr;  // first, as in il2cpp's MethodInfo
    std::string name;
    std::vector<Type*> params;
    Type* ret = nullptr;
    Invoker invoke;
};
struct Field {
    std::string name;
    Type* type = nullptr;
    size_t offset = 0;
    int flags = 0;
};
struct Class {
    std::string ns, name;
    Class* parent = nullptr;
    bool value = false;
    std::deque<Method> methods;
    std::deque<Field> fields;
    std::vector<Class*> nested;
    Type type;
};

struct Object {
    Class* cls = nullptr;
    void* monitor = nullptr;
};
struct String : Object {
    std::wstring text;
};
struct Boxed : Object {
    int64_t value = 0;
};
struct Exception : Object {
    std::string text;
};
struct TypeObject : Object {
    Class* of = nullptr;
};
struct Array : Object {
    void* bounds = nullptr;
    uintptr_t length = 0;
    Object* items[16] = {};
};
struct List : Object {
    int version = 0;
    Array* items = nullptr;
    int size = 0;
    std::vector<std::string> strings;  // List<string>
};
// UnityEngine.Object and what the page is made of.
struct UnityObject : Object {
    void* native = nullptr;
};
struct Transform;
struct GameObject : UnityObject {
    std::string name;
    bool active = true;
    Transform* transform = nullptr;
    std::vector<UnityObject*> components;
};
struct Transform : UnityObject {
    GameObject* go = nullptr;
    Transform* parent = nullptr;
    std::vector<Transform*> children;
};
struct Dropdown : UnityObject {
    Transform* transform = nullptr;
    std::vector<std::string> options;
    int value = 0;
    bool refreshed = false;
    struct Label* caption = nullptr;  // shows the chosen option
};
struct Label : UnityObject {
    Transform* transform = nullptr;
    std::string text;
};
// Writes the translated names into the dropdown beside it, once, a frame
// after it was created.
struct Localizer : UnityObject {
    Transform* transform = nullptr;
    bool ran = false;
};
struct Option : Object {  // a row's settings object, not a Unity object
    char pad[24] = {};
    GameObject* root = nullptr;
    void* unused = nullptr;
    Dropdown* dropdown = nullptr;
    Label* label = nullptr;
    List* values = nullptr;
};
struct Page : UnityObject {
    char pad[8] = {};
    List* options = nullptr;
};

// HDRP's side: only what the bridge reads, in an order of its own.
struct ViewConstants {
    float unused[4];
    float proj[16];
    float view[16];
    float pos[3];
};
struct HdCamera : Object {
    int frame = 0;
    float jitter[4] = {};
    bool first = false;
    float zBuffer[4] = {};
    ViewConstants main = {};
    int height = 0;
    int width = 0;
};
struct Parameters {  // a struct: no object header
    bool reset = false;
    float exposure = 0;
    HdCamera* camera = nullptr;
};
struct CommandBuffer : Object {
    std::vector<std::function<void()>> commands;
};
struct RenderGraphContext : Object {
    void* context = nullptr;
    CommandBuffer* cmd = nullptr;
};

constexpr size_t kHeader = 16;

FakeGa g;
std::deque<Class> g_classes;
std::deque<Type> g_types;
std::vector<Class*> g_top;
std::set<Object*> g_handles;
Class *cString, *cBoxed, *cException, *cType, *cListString, *cGameObject, *cTransform, *cDropdown, *cLabel, *cLocalizer, *cPage,
    *cDlss, *cOther, *cHdCamera, *cCommandBuffer, *cContext, *cListOptions, *cObject, *cComponent;
Page* g_page = nullptr;
Transform* g_group = nullptr;
CommandBuffer* g_cmd = nullptr;
Type* g_wrong = nullptr;

bool Hidden(const std::string& name) { return g.hide && name == g.hide; }
bool Retyped(const std::string& name) { return g.retype && name == g.retype; }

// ---- The "compiled" functions the bridge hooks.

volatile int g_sinkhole = 0;

__declspec(noinline) void InternalRender(void* self, const Parameters* p, void* resources, CommandBuffer* cmd,
                                         const void* method) {
    // Enough work to keep the arguments in saved registers.
    g_sinkhole = g_sinkhole + (self ? 1 : 0) + (resources ? 1 : 0);
    if (p->camera) p->camera->frame++;
    g_sinkhole = g_sinkhole + (cmd ? 1 : 0) + (method ? 1 : 0);
    if (g_sinkhole > 1000000) InternalRender(self, p, resources, cmd, method);
    ++g.dlssPasses;
}

struct FinalTargetData : Object {
    void (*bind)(void*) = nullptr;
    void* user = nullptr;
};
bool g_bound = false;  // the running pass has bound its target

__declspec(noinline) void FinalTargetPass(void* self, FinalTargetData* data, RenderGraphContext* context,
                                          const void* method) {
    const FinalTargetData d = *data;
    context->cmd->commands.push_back([d] {
        if (d.bind) d.bind(d.user);
        g_bound = true;
    });
    g_sinkhole = g_sinkhole + (self ? 1 : 0) + (method ? 1 : 0);
    if (g_sinkhole > 1000000) FinalTargetPass(self, data, context, method);
    ++g.finalTargetPasses;
}

// HDRP's own interface pass: there, but only for HDR displays.
void OverlayPass(void*, void*, RenderGraphContext*, const void*) {}

__declspec(noinline) void PageUpdate(Page* self, const void* method) {
    g_sinkhole = g_sinkhole + (self ? 1 : 0) + (method ? 1 : 0);
    if (g.labelFights)
        for (Transform* t : g_group->children)
            for (Transform* c : t->children)
                for (UnityObject* o : c->go->components)
                    if (o->cls == cLabel && g_sinkhole % 2) static_cast<Label*>(o)->text = "Dlss";
    if (g_sinkhole > 1000000) PageUpdate(self, method);
}

void IssueEvent(CommandBuffer* cmd, void (*callback)(int, void*), int id, void* data) {
    cmd->commands.push_back([=] {
        callback(id, data);
        ++g.eventsRun;
        if (!g_bound) ++g.eventsUnbound;
    });
}
bool CursorVisible() { return g.cursorVisible; }
float TimeScale() { return g.timeScale; }

// ---- Building the classes.

Type* T(const std::string& name, Class* cls = nullptr) {
    for (Type& t : g_types)
        if (t.name == name && (t.cls == cls || !cls)) return &t;
    g_types.push_back(Type{name, cls});
    return &g_types.back();
}

Class* C(const char* ns, const char* name, Class* parent = nullptr, Class* outer = nullptr) {
    g_classes.push_back(Class{});
    Class* c = &g_classes.back();
    c->ns = ns;
    c->name = name;
    c->parent = parent;
    c->type.name = outer ? outer->type.name + "." + name : std::string(ns) + (*ns ? "." : "") + name;
    c->type.cls = c;
    if (outer) {
        outer->nested.push_back(c);
    } else {
        g_top.push_back(c);
    }
    return c;
}

void F(Class* c, const char* name, const std::string& type, size_t offset, Class* typeClass = nullptr) {
    c->fields.push_back(Field{name, T(type, typeClass), offset, 0x0006});
}

void M(Class* c, const char* name, std::vector<std::string> params, const std::string& ret, Invoker invoke,
       void* code = reinterpret_cast<void*>(&IssueEvent)) {
    Method m;
    m.code = code;
    m.name = name;
    for (const std::string& p : params) m.params.push_back(T(p));
    m.ret = T(ret);
    m.invoke = std::move(invoke);
    c->methods.push_back(std::move(m));
}

Object* Box(int64_t v) {
    Boxed* b = new Boxed();
    b->cls = cBoxed;
    b->value = v;
    return b;
}
String* NewString(const std::string& s) {
    String* o = new String();
    o->cls = cString;
    o->text.assign(s.begin(), s.end());
    return o;
}
std::string Narrow(Object* s) {
    std::string r;
    for (wchar_t c : static_cast<String*>(s)->text) r.push_back(static_cast<char>(c));
    return r;
}
struct Thrown {
    std::string text;
};

// ---- The page.

char g_native = 0;
template <class O>
O* New(Class* c) {
    O* o = new O();
    o->cls = c;
    o->native = &g_native;
    return o;
}

Transform* NewGameObject(const std::string& name, Transform* parent) {
    GameObject* go = New<GameObject>(cGameObject);
    go->name = name;
    Transform* t = New<Transform>(cTransform);
    go->transform = t;
    t->go = go;
    t->parent = parent;
    if (parent) parent->children.push_back(t);
    return t;
}

Transform* Clone(Transform* t, Transform* parent) {
    Transform* c = NewGameObject(t->go->name, parent);
    c->go->active = t->go->active;
    for (UnityObject* o : t->go->components) {
        if (o->cls == cDropdown) {
            Dropdown* d = New<Dropdown>(cDropdown);
            d->options = static_cast<Dropdown*>(o)->options;
            d->value = static_cast<Dropdown*>(o)->value;
            d->transform = c;
            d->caption = New<Label>(cLabel);
            d->caption->text = static_cast<Dropdown*>(o)->caption->text;
            c->go->components.push_back(d);
        } else if (o->cls == cLocalizer) {
            Localizer* l = New<Localizer>(cLocalizer);
            l->transform = c;
            c->go->components.push_back(l);
        } else {
            Label* l = New<Label>(cLabel);
            l->text = static_cast<Label*>(o)->text;
            l->transform = c;
            c->go->components.push_back(l);
        }
    }
    for (Transform* k : t->children) Clone(k, c);
    return c;
}

void DestroyTree(Transform* t) {
    for (Transform* c : t->children) DestroyTree(c);
    for (UnityObject* o : t->go->components) o->native = nullptr;
    t->native = nullptr;
    t->go->native = nullptr;
}

UnityObject* Find(Transform* t, Class* type) {
    for (UnityObject* o : t->go->components)
        if (o->cls == type) return o;
    for (Transform* c : t->children)
        if (UnityObject* o = Find(c, type)) return o;
    return nullptr;
}

Option* NewRow(Class* cls, const char* name, const char* label, std::vector<std::string> options) {
    Option* o = new Option();
    o->cls = cls;
    Transform* root = NewGameObject(name, g_group);
    Transform* icon = NewGameObject("Icon", root);
    static_cast<void>(icon);
    Transform* text = NewGameObject("Label", root);
    Transform* box = NewGameObject("Dropdown", root);
    o->label = New<Label>(cLabel);
    o->label->text = label;
    o->label->transform = text;
    text->go->components.push_back(o->label);
    o->dropdown = New<Dropdown>(cDropdown);
    o->dropdown->options = std::move(options);
    o->dropdown->transform = box;
    o->dropdown->caption = New<Label>(cLabel);
    o->dropdown->caption->text = o->dropdown->options[0];
    box->go->components.push_back(o->dropdown);
    if (g.localized) {
        Localizer* l = New<Localizer>(cLocalizer);
        l->transform = box;
        box->go->components.push_back(l);
    }
    o->root = root->go;
    return o;
}

void OpenPage() {
    g_group = NewGameObject("Graphics", nullptr);
    g_page = New<Page>(cPage);
    g_page->options = new List();
    g_page->options->cls = cListOptions;
    g_page->options->items = new Array();
    g_page->options->items->length = 16;
    Option* rows[] = {NewRow(cOther, "ShadowsOptionGui", "Shadows", {"LOW", "HIGH"}),
                      NewRow(cDlss, "DlssOptionGui", "Dlss", {"OFF", "Quality", "Balanced"}),
                      NewRow(cOther, "BloomOptionGui", "Bloom", {"OFF", "ON"})};
    rows[1]->dropdown->value = 1;
    for (Option* o : rows) g_page->options->items->items[g_page->options->size++] = o;
}
void ClosePage() {
    if (g_group) DestroyTree(g_group);
    g_group = nullptr;
    g_page = nullptr;
}
void Localize(Transform* t) {
    auto& all = t->go->components;
    for (UnityObject* o : all) {
        if (o->cls != cLocalizer || static_cast<Localizer*>(o)->ran) continue;
        static_cast<Localizer*>(o)->ran = true;
        Dropdown* d = static_cast<Dropdown*>(Find(t, cDropdown));
        const char* words[] = {"Aus", "Qualitaet", "Ausgewogen"};
        for (size_t i = 0; i < d->options.size() && i < 3; ++i) d->options[i] = words[i];
        d->caption->text = d->options[static_cast<size_t>(d->value)];
    }
    for (Transform* c : t->children) Localize(c);
}
void UpdatePage() {
    if (!g_page) return;
    PageUpdate(g_page, nullptr);
    Localize(g_group);
}

Transform* RowAt(int i) { return g_group->children[static_cast<size_t>(i)]; }
Dropdown* DropdownAt(int i) { return static_cast<Dropdown*>(Find(RowAt(i), cDropdown)); }
int RowCount() { return g_group ? static_cast<int>(g_group->children.size()) : 0; }
const char* RowName(int i) { return RowAt(i)->go->name.c_str(); }
const char* RowLabel(int i) { return static_cast<Label*>(Find(RowAt(i), cLabel))->text.c_str(); }
const char* RowOptions(int i) {
    static std::string s;
    s.clear();
    for (const std::string& o : DropdownAt(i)->options) s += (s.empty() ? "" : "|") + o;
    return s.c_str();
}
int RowValue(int i) { return DropdownAt(i)->value; }
const char* RowCaption(int i) { return DropdownAt(i)->caption->text.c_str(); }
bool RowActive(int i) { return RowAt(i)->go->active; }
void Choose(int i, int value) {
    // The game's own rows write a setting; a copied dropdown has no listener.
    if (RowAt(i)->go->name == "DlssOptionGui") ++g.gameSettingWrites;
    DropdownAt(i)->value = value;
    DropdownAt(i)->caption->text = DropdownAt(i)->options[static_cast<size_t>(value)];
}

// ---- The renderer.

void SetCamera(void* camera, const FakeGaCamera* d) {
    HdCamera* c = static_cast<HdCamera*>(camera);
    std::memcpy(c->main.view, d->view, sizeof(d->view));
    std::memcpy(c->main.proj, d->proj, sizeof(d->proj));
    std::memcpy(c->main.pos, d->pos, sizeof(d->pos));
    std::memcpy(c->jitter, d->jitter, sizeof(d->jitter));
    std::memcpy(c->zBuffer, d->zBuffer, sizeof(d->zBuffer));
    c->width = d->width;
    c->height = d->height;
    c->first = d->firstFrame;
}
void* NewCamera(const FakeGaCamera* d) {
    HdCamera* c = new HdCamera();
    c->cls = cHdCamera;
    SetCamera(c, d);
    return c;
}
void RunDlssPass(void* camera) {
    Parameters p;
    p.camera = static_cast<HdCamera*>(camera);
    static Object pass, resources;
    InternalRender(&pass, &p, &resources, g_cmd, nullptr);
}
void RunFinalTargetPass(void (*bindTarget)(void*), void* user) {
    static Object lambda;
    static RenderGraphContext context;
    FinalTargetData data;
    data.bind = bindTarget;
    data.user = user;
    context.cls = cContext;
    context.cmd = g_cmd;
    g_bound = false;
    FinalTargetPass(&lambda, &data, &context, nullptr);
    for (const auto& c : g_cmd->commands) c();  // ExecuteCommandBuffer, Submit
    g_cmd->commands.clear();
}

const std::string kHdrp = "UnityEngine.Rendering.HighDefinition";

void Build() {
    const auto none = [](void*, void**) -> Object* { return nullptr; };
    cObject = C("UnityEngine", "Object");
    cComponent = C("UnityEngine", "Component", cObject);
    cGameObject = C("UnityEngine", "GameObject", cObject);
    cTransform = C("UnityEngine", "Transform", cComponent);
    cString = C("System", "String");
    cBoxed = C("System", "Int32");
    cException = C("System", "Exception");
    cType = C("System", "RuntimeType");
    F(cObject, "m_CachedPtr", "System.IntPtr", offsetof(UnityObject, native));

    // HDRP.
    Class* pass = C(kHdrp.c_str(), "DLSSPass");
    Class* params = C("", "Parameters", nullptr, pass);
    params->value = true;
    C("", "CameraResources", nullptr, pass);
    cHdCamera = C(kHdrp.c_str(), "HDCamera");
    Class* views = C("", "ViewConstants", nullptr, cHdCamera);
    views->value = true;
    const std::string hd = kHdrp + ".HDCamera";
    F(params, "resetHistory", "System.Boolean", kHeader + offsetof(Parameters, reset));
    F(params, "hdCamera", hd, kHeader + offsetof(Parameters, camera), cHdCamera);
    F(views, "viewMatrix", "UnityEngine.Matrix4x4", kHeader + offsetof(ViewConstants, view));
    F(views, "projMatrix", "UnityEngine.Matrix4x4", kHeader + offsetof(ViewConstants, proj));
    F(views, "worldSpaceCameraPos", "UnityEngine.Vector3", kHeader + offsetof(ViewConstants, pos));
    F(cHdCamera, "mainViewConstants", hd + ".ViewConstants", offsetof(HdCamera, main), views);
    F(cHdCamera, "taaJitter", "UnityEngine.Vector4", offsetof(HdCamera, jitter));
    F(cHdCamera, "zBufferParams", "UnityEngine.Vector4", offsetof(HdCamera, zBuffer));
    F(cHdCamera, "<actualWidth>k__BackingField", "System.Int32", offsetof(HdCamera, width));
    F(cHdCamera, "<actualHeight>k__BackingField", "System.Int32", offsetof(HdCamera, height));
    F(cHdCamera, "<isFirstFrame>k__BackingField", "System.Boolean", offsetof(HdCamera, first));
    cCommandBuffer = C("UnityEngine.Rendering", "CommandBuffer");
    M(pass, "Render", {}, "System.Void", none);
    M(pass, "InternalNVIDIARender",
      {kHdrp + ".DLSSPass.Parameters&", kHdrp + ".DLSSPass.CameraResources", "UnityEngine.Rendering.CommandBuffer"},
      "System.Void", none, reinterpret_cast<void*>(&InternalRender));
    Class* pipeline = C(kHdrp.c_str(), "HDRenderPipeline");
    C("", "RenderScreenSpaceOverlayData", nullptr, pipeline);
    C("", "SetFinalTargetPassData", nullptr, pipeline);
    Class* lambdas = C("", "<>c", nullptr, pipeline);
    const std::string graph = "UnityEngine.Experimental.Rendering.RenderGraphModule";
    M(lambdas, "<RenderSky>b__77_0", {}, "System.Void", none);
    M(lambdas, "<RenderScreenSpaceOverlayUI>b__1200_0",
      {kHdrp + ".HDRenderPipeline.RenderScreenSpaceOverlayData", graph + ".RenderGraphContext"}, "System.Void", none,
      reinterpret_cast<void*>(&OverlayPass));
    M(lambdas, "<SetFinalTarget>b__1100_0",
      {kHdrp + ".HDRenderPipeline.SetFinalTargetPassData", graph + ".RenderGraphContext"}, "System.Void", none,
      reinterpret_cast<void*>(&FinalTargetPass));
    cContext = C(graph.c_str(), "RenderGraphContext");
    F(cContext, "cmd", "UnityEngine.Rendering.CommandBuffer", offsetof(RenderGraphContext, cmd), cCommandBuffer);
    g_cmd = new CommandBuffer();
    g_cmd->cls = cCommandBuffer;

    // TextMesh Pro and lists.
    cDropdown = C("TMPro", "TMP_Dropdown", cComponent);
    Class* text = C("TMPro", "TMP_Text", cComponent);
    cLabel = C("TMPro", "TextMeshProUGUI", text);
    cLocalizer = C("UnityEngine.Localization.PropertyVariants", "GameObjectLocalizer", cComponent);
    cListString = C("System.Collections.Generic", "List`1");
    cListString->type.name = "System.Collections.Generic.List<System.String>";
    cListOptions = C("System.Collections.Generic", "List`1");
    F(cListOptions, "_items", "T[]", offsetof(List, items));
    F(cListOptions, "_size", "System.Int32", offsetof(List, size));

    // The settings page.
    Class* pageBase = C("Sons.Gui.Options", "OptionsGui", cComponent);
    cPage = C("Sons.Gui.Options", "GraphicsOptionsGui", pageBase);
    F(pageBase, "_menuOptions", "System.Collections.Generic.List<Sons.Gui.Options.MenuOptionGui>",
      offsetof(Page, options), cListOptions);
    M(cPage, "OnPostUpdate", {}, "System.Void", none, reinterpret_cast<void*>(&PageUpdate));
    Class* row = C("Sons.Gui.Options", "CustomMenuOptionGui");
    F(row, "_optionGuiRoot", "UnityEngine.GameObject", offsetof(Option, root), cGameObject);
    F(row, "_dropdown", "Sons.UiElements.SonsDropdown", offsetof(Option, dropdown), cDropdown);
    F(row, "_label", "TMPro.TMP_Text", offsetof(Option, label), text);
    F(row, "_valueOptions", "System.Collections.Generic.List<System.String>", offsetof(Option, values), cListString);
    cDlss = C("Sons.Gui.Options", "DlssOptionGui", row);
    cOther = C("Sons.Gui.Options", "ShadowsOptionGui", row);

    // The methods the row is made with.
    M(cObject, "Instantiate", {"UnityEngine.Object"}, "UnityEngine.Object", none);
    M(cObject, "Instantiate", {"UnityEngine.Object", "UnityEngine.Transform"}, "UnityEngine.Object",
      [](void*, void** a) -> Object* {
          if (g.throwInClone) throw Thrown{"System.NullReferenceException"};
          ++g.clones;
          return Clone(static_cast<GameObject*>(a[0])->transform, static_cast<Transform*>(a[1]))->go;
      });
    M(cObject, "DestroyImmediate", {"UnityEngine.Object", "System.Boolean"}, "System.Void", none);
    M(cObject, "DestroyImmediate", {"UnityEngine.Object"}, "System.Void", [](void*, void** a) -> Object* {
        Localizer* l = static_cast<Localizer*>(a[0]);
        auto& all = l->transform->go->components;
        for (size_t i = 0; i < all.size(); ++i)
            if (all[i] == l) all.erase(all.begin() + static_cast<ptrdiff_t>(i--));
        l->native = nullptr;
        return nullptr;
    });
    M(cObject, "set_name", {"System.String"}, "System.Void", [](void* s, void** a) -> Object* {
        static_cast<GameObject*>(s)->name = Narrow(static_cast<Object*>(a[0]));
        return nullptr;
    });
    M(cGameObject, "get_transform", {}, "UnityEngine.Transform",
      [](void* s, void**) -> Object* { return static_cast<GameObject*>(s)->transform; });
    M(cGameObject, "SetActive", {"System.Boolean"}, "System.Void", [](void* s, void** a) -> Object* {
        static_cast<GameObject*>(s)->active = *static_cast<bool*>(a[0]);
        return nullptr;
    });
    M(cGameObject, "GetComponentInChildren", {"System.Type", "System.Boolean"}, "UnityEngine.Component",
      [](void* s, void** a) -> Object* {
          return Find(static_cast<GameObject*>(s)->transform, static_cast<TypeObject*>(a[0])->of);
      });
    M(cComponent, "get_transform", {}, "UnityEngine.Transform", [](void* s, void**) -> Object* {
        Object* o = static_cast<Object*>(s);
        if (o->cls == cLabel) return static_cast<Label*>(o)->transform;
        if (o->cls == cDropdown) return static_cast<Dropdown*>(o)->transform;
        return o;
    });
    M(cComponent, "GetComponent", {"System.Type"}, "UnityEngine.Component", [](void* s, void** a) -> Object* {
        for (UnityObject* o : static_cast<Transform*>(s)->go->components)
            if (o->cls == static_cast<TypeObject*>(a[0])->of) return o;
        return nullptr;
    });
    M(cTransform, "get_parent", {}, "UnityEngine.Transform",
      [](void* s, void**) -> Object* { return static_cast<Transform*>(s)->parent; });
    M(cTransform, "GetSiblingIndex", {}, "System.Int32", [](void* s, void**) -> Object* {
        Transform* t = static_cast<Transform*>(s);
        for (size_t i = 0; t->parent && i < t->parent->children.size(); ++i)
            if (t->parent->children[i] == t) return Box(static_cast<int64_t>(i));
        return Box(0);
    });
    M(cTransform, "SetSiblingIndex", {"System.Int32"}, "System.Void", [](void* s, void** a) -> Object* {
        Transform* t = static_cast<Transform*>(s);
        auto& kids = t->parent->children;
        for (size_t i = 0; i < kids.size(); ++i)
            if (kids[i] == t) kids.erase(kids.begin() + static_cast<ptrdiff_t>(i--));
        kids.insert(kids.begin() + *static_cast<int*>(a[0]), t);
        return nullptr;
    });
    M(cTransform, "GetChild", {"System.Int32"}, "UnityEngine.Transform", [](void* s, void** a) -> Object* {
        auto& kids = static_cast<Transform*>(s)->children;
        const size_t i = static_cast<size_t>(*static_cast<int*>(a[0]));
        if (i >= kids.size()) throw Thrown{"UnityException: Transform child out of bounds"};
        return kids[i];
    });
    const std::string strings = "System.Collections.Generic.List<System.String>";
    M(cDropdown, "ClearOptions", {}, "System.Void", [](void* s, void**) -> Object* {
        static_cast<Dropdown*>(s)->options.clear();
        static_cast<Dropdown*>(s)->value = 0;
        return nullptr;
    });
    M(cDropdown, "AddOptions", {"System.Collections.Generic.List<UnityEngine.Sprite>"}, "System.Void", none);
    M(cDropdown, "AddOptions", {strings}, "System.Void", [](void* s, void** a) -> Object* {
        for (const std::string& o : static_cast<List*>(a[0])->strings) static_cast<Dropdown*>(s)->options.push_back(o);
        return nullptr;
    });
    M(cDropdown, "get_value", {}, "System.Int32",
      [](void* s, void**) -> Object* { return Box(static_cast<Dropdown*>(s)->value); });
    M(cDropdown, "SetValueWithoutNotify", {"System.Int32"}, "System.Void", [](void* s, void** a) -> Object* {
        static_cast<Dropdown*>(s)->value = *static_cast<int*>(a[0]);
        return nullptr;
    });
    M(cDropdown, "RefreshShownValue", {}, "System.Void", [](void* s, void**) -> Object* {
        Dropdown* d = static_cast<Dropdown*>(s);
        d->refreshed = true;
        d->caption->text = d->options.empty() ? "" : d->options[static_cast<size_t>(d->value)];
        return nullptr;
    });
    M(cDropdown, "get_captionText", {}, "TMPro.TMP_Text",
      [](void* s, void**) -> Object* { return static_cast<Dropdown*>(s)->caption; });
    M(text, "get_text", {}, "System.String",
      [](void* s, void**) -> Object* { return NewString(static_cast<Label*>(s)->text); });
    M(text, "set_text", {"System.String"}, "System.Void", [](void* s, void** a) -> Object* {
        static_cast<Label*>(s)->text = Narrow(static_cast<Object*>(a[0]));
        return nullptr;
    });
    M(cListString, ".ctor", {"System.Int32"}, "System.Void", none);
    M(cListString, ".ctor", {}, "System.Void", none);
    M(cListString, "Add", {"System.String"}, "System.Void", [](void* s, void** a) -> Object* {
        static_cast<List*>(s)->strings.push_back(Narrow(static_cast<Object*>(a[0])));
        return nullptr;
    });
    g_wrong = T("System.UInt64");
}

FakeGa* Init() {
    static bool done = false;
    if (!done) {
        done = true;
        g.attached = true;
        g.timeScale = 1;
        g.NewCamera = NewCamera;
        g.SetCamera = SetCamera;
        g.RunDlssPass = RunDlssPass;
        g.RunFinalTargetPass = RunFinalTargetPass;
        g.OpenPage = OpenPage;
        g.ClosePage = ClosePage;
        g.UpdatePage = UpdatePage;
        g.RowCount = RowCount;
        g.RowName = RowName;
        g.RowLabel = RowLabel;
        g.RowOptions = RowOptions;
        g.RowValue = RowValue;
        g.RowCaption = RowCaption;
        g.RowActive = RowActive;
        g.Choose = Choose;
        Build();
    }
    return &g;
}

char* CopyText(const std::string& s) {
    char* p = static_cast<char*>(std::malloc(s.size() + 1));
    if (p) std::memcpy(p, s.c_str(), s.size() + 1);
    return p;
}

template <class C2, class I>
auto* Next(C2& items, void** iter, I match) {
    size_t i = reinterpret_cast<size_t>(*iter);
    for (; i < items.size(); ++i)
        if (match(items[i])) break;
    *iter = reinterpret_cast<void*>(i + 1);
    return i < items.size() ? &items[i] : nullptr;
}

}  // namespace

// ---- The exports.

EXPORT FakeGa* FakeGaGet() { return Init(); }

EXPORT const void* il2cpp_get_corlib() { return Init(); }
EXPORT void* il2cpp_domain_get() { return Init(); }
EXPORT void* il2cpp_thread_current() { return Init()->attached ? &g : nullptr; }
EXPORT const void** il2cpp_domain_get_assemblies(const void*, size_t* count) {
    static const void* two[2] = {&g, &g_classes};
    *count = 2;
    return two;
}
EXPORT const void* il2cpp_assembly_get_image(const void* a) { return a; }
EXPORT Class* il2cpp_class_from_name(const void* image, const char* ns, const char* name) {
    if (image == &g || Hidden(name)) return nullptr;  // everything is in the second assembly
    for (Class* c : g_top)
        if (c->ns == ns && c->name == name) return c;
    return nullptr;
}
EXPORT Class* il2cpp_class_get_nested_types(Class* c, void** iter) {
    Class** n = Next(c->nested, iter, [](Class* x) { return !Hidden(x->name); });
    return n ? *n : nullptr;
}
EXPORT const char* il2cpp_class_get_name(Class* c) { return c->name.c_str(); }
EXPORT Class* il2cpp_class_get_parent(Class* c) { return c->parent; }
EXPORT bool il2cpp_class_is_valuetype(const Class* c) { return c->value; }
EXPORT const Method* il2cpp_class_get_methods(Class* c, void** iter) {
    return Next(c->methods, iter, [](const Method& m) { return !Hidden(m.name); });
}
EXPORT const Type* il2cpp_class_get_type(Class* c) { return &c->type; }
EXPORT Class* il2cpp_class_from_type(const Type* t) { return t->cls; }
EXPORT const char* il2cpp_method_get_name(const Method* m) { return m->name.c_str(); }
EXPORT uint32_t il2cpp_method_get_param_count(const Method* m) { return static_cast<uint32_t>(m->params.size()); }
EXPORT const Type* il2cpp_method_get_param(const Method* m, uint32_t i) {
    return Retyped(m->name) && i == 0 ? g_wrong : m->params[i];
}
EXPORT const Type* il2cpp_method_get_return_type(const Method* m) { return m->ret; }
EXPORT char* il2cpp_type_get_name(const Type* t) { return CopyText(t->name); }
EXPORT void il2cpp_free(void* p) { std::free(p); }
EXPORT Field* il2cpp_class_get_field_from_name(Class* c, const char* name) {
    if (Hidden(name)) return nullptr;
    for (; c; c = c->parent)
        for (Field& f : c->fields)
            if (f.name == name) return &f;
    return nullptr;
}
EXPORT size_t il2cpp_field_get_offset(Field* f) { return f->offset; }
EXPORT int il2cpp_field_get_flags(Field* f) { return f->flags; }
EXPORT const Type* il2cpp_field_get_type(Field* f) { return Retyped(f->name) ? g_wrong : f->type; }
EXPORT void* il2cpp_resolve_icall(const char* name) {
    const std::string n = name;
    if (Hidden(n)) return nullptr;
    if (n == "UnityEngine.Cursor::get_visible") return reinterpret_cast<void*>(&CursorVisible);
    if (n == "UnityEngine.Time::get_timeScale") return reinterpret_cast<void*>(&TimeScale);
    if (n == "UnityEngine.Rendering.CommandBuffer::IssuePluginEventAndDataInternal")
        return reinterpret_cast<void*>(&IssueEvent);
    return nullptr;
}
EXPORT Object* il2cpp_type_get_object(const Type* t) {
    TypeObject* o = new TypeObject();
    o->cls = cType;
    o->of = t->cls;
    return o;
}
EXPORT Class* il2cpp_object_get_class(Object* o) { return o->cls; }
EXPORT Object* il2cpp_object_new(Class* c) {
    List* l = new List();
    l->cls = c;
    return l;
}
EXPORT void* il2cpp_object_unbox(Object* o) { return &static_cast<Boxed*>(o)->value; }
EXPORT Object* il2cpp_runtime_invoke(const Method* m, void* self, void** args, Object** exc) {
    *exc = nullptr;
    try {
        return m->invoke(self, args);
    } catch (const Thrown& t) {
        Exception* e = new Exception();
        e->cls = cException;
        e->text = t.text;
        *exc = e;
        return nullptr;
    }
}
EXPORT void il2cpp_format_exception(const Object* e, char* message, int size) {
    strncpy_s(message, static_cast<size_t>(size), static_cast<const Exception*>(e)->text.c_str(), _TRUNCATE);
}
EXPORT Object* il2cpp_string_new(const char* s) { return NewString(s); }
EXPORT int32_t il2cpp_string_length(Object* s) { return static_cast<int32_t>(static_cast<String*>(s)->text.size()); }
EXPORT const wchar_t* il2cpp_string_chars(Object* s) { return static_cast<String*>(s)->text.c_str(); }
EXPORT uintptr_t il2cpp_gchandle_new(Object* o, bool) {
    g_handles.insert(o);
    g.handles = static_cast<int>(g_handles.size());
    return reinterpret_cast<uintptr_t>(o);
}
EXPORT Object* il2cpp_gchandle_get_target(uintptr_t h) { return reinterpret_cast<Object*>(h); }
EXPORT void il2cpp_gchandle_free(uintptr_t h) {
    g_handles.erase(reinterpret_cast<Object*>(h));
    g.handles = static_cast<int>(g_handles.size());
}
EXPORT uint32_t il2cpp_array_object_header_size() { return static_cast<uint32_t>(offsetof(Array, items)); }
EXPORT uint32_t il2cpp_array_length(Object* a) { return static_cast<uint32_t>(static_cast<Array*>(a)->length); }
