#pragma once
// Everything the bridge asks the game's scripting runtime, by NAME, through
// the il2cpp_* functions GameAssembly.dll exports. No offset or address of
// one game build is compiled in: classes, methods and fields are looked up at
// run time, and their parameter and field types are compared with what the
// caller expects, so that a game update makes a lookup fail with a reason
// instead of reading the wrong memory.
//
// Threads: every call except Bind and RuntimeReady needs a thread that is
// attached to the runtime. The bridge calls them on Unity's main thread only
// (unity_host.h), which the runtime attached itself.
//
// Managed objects: the garbage collector does not move objects, but it frees
// what only native memory refers to. A pointer on the stack of the main
// thread keeps its object alive for the duration of a hook; anything kept
// longer needs a ManagedRef.
#include <windows.h>

#include <cstddef>
#include <cstdint>
#include <initializer_list>
#include <string>
#include <vector>

namespace sfg {

struct Il2CppClass;
struct Il2CppMethod;   // MethodInfo: its first member is the compiled function
struct Il2CppField;
struct Il2CppType;
struct Il2CppImage;
struct Il2CppObject;

// A method and the exact types it must have, in il2cpp_type_get_name's
// spelling ("System.Int32", "Namespace.Outer.Nested&").
struct MethodSpec {
    const char* name = nullptr;
    std::vector<const char*> params;
    const char* returns = "System.Void";
    bool prefix = false;  // name is the start of a compiler-generated name ("<Render>b__")
};

class Il2CppApi {
public:
    static Il2CppApi& Get();

    // Looks up the exports of GameAssembly.dll. False with the missing names.
    bool Bind(HMODULE gameAssembly, std::string* error);
    bool Bound() const { return module_ != nullptr; }
    HMODULE Module() const { return module_; }
    // The runtime is initialised and the calling thread is attached to it.
    // Safe at any time after Bind.
    bool RuntimeReady() const;
    void Unbind();  // tests

    // nested: "Outer/Inner" names are given as FindClass(ns, "Outer", "Inner").
    Il2CppClass* FindClass(const char* ns, const char* name, const char* nested, std::string* error) const;
    const Il2CppMethod* FindMethod(Il2CppClass* cls, const MethodSpec& spec, std::string* error) const;
    // The compiled function, checked to lie in executable code of GameAssembly.dll.
    void* MethodCode(const Il2CppMethod* method, std::string* error) const;
    // The field's offset from the start of the object, or of the raw struct
    // for a value type; -1 when it is missing, static or of another type.
    // type may be nullptr (any).
    int FieldOffset(Il2CppClass* cls, const char* name, const char* type, std::string* error) const;
    Il2CppClass* FieldClass(Il2CppClass* cls, const char* name) const;  // the class of the field's type
    // An internal call of UnityPlayer.dll, such as "UnityEngine.Cursor::get_visible".
    void* ResolveIcall(const char* name) const;

    std::string ClassName(Il2CppClass* cls) const;  // without the namespace; "" for nullptr
    Il2CppClass* ClassOf(Il2CppObject* object) const;
    bool IsA(Il2CppObject* object, Il2CppClass* cls) const;  // the class itself or a base class
    Il2CppObject* TypeObject(Il2CppClass* cls) const;        // System.Type, for GetComponent(Type)

    // il2cpp_runtime_invoke: a managed exception is caught and returned as
    // *error. args are object references, or pointers to value types.
    bool Invoke(const Il2CppMethod* method, void* self, std::initializer_list<void*> args, Il2CppObject** result,
                std::string* error) const;
    // Invoke for a method that returns a value type of at most 8 bytes.
    bool InvokeValue(const Il2CppMethod* method, void* self, std::initializer_list<void*> args, void* value,
                     size_t size, std::string* error) const;
    Il2CppObject* NewString(const char* utf8) const;
    std::string StringText(Il2CppObject* string) const;
    Il2CppObject* NewObject(Il2CppClass* cls) const;  // no constructor call
    // The elements of a List<T> of a reference type.
    std::vector<Il2CppObject*> ListItems(Il2CppObject* list) const;

    uintptr_t NewHandle(Il2CppObject* object) const;
    Il2CppObject* HandleTarget(uintptr_t handle) const;
    void FreeHandle(uintptr_t handle) const;

private:
    struct Exports;
    std::string TypeName(const Il2CppType* type) const;
    std::string Signature(const Il2CppMethod* method) const;

    HMODULE module_ = nullptr;
    Exports* e_ = nullptr;
};

// Keeps a managed object alive across frames (a strong GC handle).
class ManagedRef {
public:
    ManagedRef() = default;
    ~ManagedRef() { Reset(); }
    ManagedRef(const ManagedRef&) = delete;
    ManagedRef& operator=(const ManagedRef&) = delete;
    void Set(Il2CppObject* object);
    Il2CppObject* Get() const;
    void Reset();
    explicit operator bool() const { return handle_ != 0; }

private:
    uintptr_t handle_ = 0;
};

// The spelling both sides of a type comparison are brought to: '+' and '/'
// between nested names become '.', and the "`1" of a generic class goes.
std::string NormalizeTypeName(std::string name);

// Copies size bytes; false instead of a crash when from cannot be read.
bool SafeRead(const void* from, void* to, size_t size);
template <class T>
bool SafeReadAt(const void* base, int offset, T* out) {
    if (!base || offset < 0) return false;
    return SafeRead(static_cast<const uint8_t*>(base) + offset, out, sizeof(T));
}

}  // namespace sfg
