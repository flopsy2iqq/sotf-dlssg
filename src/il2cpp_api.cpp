#include "il2cpp_api.h"

#include <cstring>

namespace sfg {

namespace {

// Il2CppObject: the class pointer and the monitor. Field offsets of value
// types count it, although an unboxed struct does not have it.
constexpr int kObjectHeader = 16;

bool ExecutableIn(HMODULE module, const void* code) {
    MEMORY_BASIC_INFORMATION mbi{};
    if (!code || !VirtualQuery(code, &mbi, sizeof(mbi))) return false;
    constexpr DWORD kExecute =
        PAGE_EXECUTE | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY;
    return mbi.AllocationBase == module && mbi.State == MEM_COMMIT && (mbi.Protect & kExecute) != 0;
}

void Set(std::string* error, const std::string& text) {
    if (error) *error = text;
}

}  // namespace

struct Il2CppApi::Exports {
    const Il2CppImage* (*get_corlib)();
    void* (*domain_get)();
    void* (*thread_current)();
    const void** (*domain_get_assemblies)(const void* domain, size_t* count);
    const Il2CppImage* (*assembly_get_image)(const void* assembly);
    Il2CppClass* (*class_from_name)(const Il2CppImage*, const char* ns, const char* name);
    Il2CppClass* (*class_get_nested_types)(Il2CppClass*, void** iter);
    const char* (*class_get_name)(Il2CppClass*);
    Il2CppClass* (*class_get_parent)(Il2CppClass*);
    bool (*class_is_valuetype)(const Il2CppClass*);
    const Il2CppMethod* (*class_get_methods)(Il2CppClass*, void** iter);
    const Il2CppType* (*class_get_type)(Il2CppClass*);
    Il2CppClass* (*class_from_type)(const Il2CppType*);
    const char* (*method_get_name)(const Il2CppMethod*);
    uint32_t (*method_get_param_count)(const Il2CppMethod*);
    const Il2CppType* (*method_get_param)(const Il2CppMethod*, uint32_t index);
    const Il2CppType* (*method_get_return_type)(const Il2CppMethod*);
    char* (*type_get_name)(const Il2CppType*);
    void (*free)(void*);
    Il2CppField* (*class_get_field_from_name)(Il2CppClass*, const char* name);
    size_t (*field_get_offset)(Il2CppField*);
    int (*field_get_flags)(Il2CppField*);
    const Il2CppType* (*field_get_type)(Il2CppField*);
    void* (*resolve_icall)(const char* name);
    Il2CppObject* (*type_get_object)(const Il2CppType*);
    Il2CppClass* (*object_get_class)(Il2CppObject*);
    Il2CppObject* (*object_new)(const Il2CppClass*);
    void* (*object_unbox)(Il2CppObject*);
    Il2CppObject* (*runtime_invoke)(const Il2CppMethod*, void* self, void** args, Il2CppObject** exc);
    void (*format_exception)(const Il2CppObject* exc, char* message, int size);
    Il2CppObject* (*string_new)(const char*);
    int32_t (*string_length)(Il2CppObject*);
    const wchar_t* (*string_chars)(Il2CppObject*);
    uintptr_t (*gchandle_new)(Il2CppObject*, bool pinned);
    Il2CppObject* (*gchandle_get_target)(uintptr_t);
    void (*gchandle_free)(uintptr_t);
    uint32_t (*array_object_header_size)();
    uint32_t (*array_length)(Il2CppObject*);
};

Il2CppApi& Il2CppApi::Get() {
    static Il2CppApi* api = new Il2CppApi();  // never destroyed: hooks may outlive the statics
    return *api;
}

bool Il2CppApi::Bind(HMODULE module, std::string* error) {
    if (module_) return module_ == module;
    static Exports exports;
    std::string missing;
    const auto get = [&](const char* name, auto& fn) {
        const std::string full = std::string("il2cpp_") + name;
        void* p = reinterpret_cast<void*>(GetProcAddress(module, full.c_str()));
        if (!p) missing += (missing.empty() ? "" : ", ") + full;
        std::memcpy(&fn, &p, sizeof(p));
    };
#define SFG_GET(member) get(#member, exports.member)
    SFG_GET(get_corlib);
    SFG_GET(domain_get);
    SFG_GET(thread_current);
    SFG_GET(domain_get_assemblies);
    SFG_GET(assembly_get_image);
    SFG_GET(class_from_name);
    SFG_GET(class_get_nested_types);
    SFG_GET(class_get_name);
    SFG_GET(class_get_parent);
    SFG_GET(class_is_valuetype);
    SFG_GET(class_get_methods);
    SFG_GET(class_get_type);
    SFG_GET(class_from_type);
    SFG_GET(method_get_name);
    SFG_GET(method_get_param_count);
    SFG_GET(method_get_param);
    SFG_GET(method_get_return_type);
    SFG_GET(type_get_name);
    SFG_GET(free);
    SFG_GET(class_get_field_from_name);
    SFG_GET(field_get_offset);
    SFG_GET(field_get_flags);
    SFG_GET(field_get_type);
    SFG_GET(resolve_icall);
    SFG_GET(type_get_object);
    SFG_GET(object_get_class);
    SFG_GET(object_new);
    SFG_GET(object_unbox);
    SFG_GET(runtime_invoke);
    SFG_GET(format_exception);
    SFG_GET(string_new);
    SFG_GET(string_length);
    SFG_GET(string_chars);
    SFG_GET(gchandle_new);
    SFG_GET(gchandle_get_target);
    SFG_GET(gchandle_free);
    SFG_GET(array_object_header_size);
    SFG_GET(array_length);
#undef SFG_GET
    if (!missing.empty()) {
        Set(error, "GameAssembly.dll does not export " + missing);
        return false;
    }
    e_ = &exports;
    module_ = module;
    return true;
}

void Il2CppApi::Unbind() {
    module_ = nullptr;
    e_ = nullptr;
}

bool Il2CppApi::RuntimeReady() const {
    // il2cpp_init sets the core library first and attaches its thread last.
    return e_ && e_->get_corlib() && e_->domain_get() && e_->thread_current();
}

std::string Il2CppApi::TypeName(const Il2CppType* type) const {
    if (!type) return {};
    char* raw = e_->type_get_name(type);
    if (!raw) return {};
    std::string name = NormalizeTypeName(raw);
    e_->free(raw);
    return name;
}

std::string Il2CppApi::Signature(const Il2CppMethod* method) const {
    std::string s = TypeName(e_->method_get_return_type(method)) + " " + e_->method_get_name(method) + "(";
    const uint32_t n = e_->method_get_param_count(method);
    for (uint32_t i = 0; i < n; ++i) s += (i ? ", " : "") + TypeName(e_->method_get_param(method, i));
    return s + ")";
}

Il2CppClass* Il2CppApi::FindClass(const char* ns, const char* name, const char* nested, std::string* error) const {
    if (!e_) return nullptr;
    size_t count = 0;
    const void** assemblies = e_->domain_get_assemblies(e_->domain_get(), &count);
    Il2CppClass* cls = nullptr;
    for (size_t i = 0; i < count && !cls; ++i) {
        const Il2CppImage* image = e_->assembly_get_image(assemblies[i]);
        if (image) cls = e_->class_from_name(image, ns, name);
    }
    if (!cls) {
        Set(error, std::string("class ") + ns + (*ns ? "." : "") + name + " not found");
        return nullptr;
    }
    if (!nested) return cls;
    void* iter = nullptr;
    while (Il2CppClass* inner = e_->class_get_nested_types(cls, &iter))
        if (std::strcmp(e_->class_get_name(inner), nested) == 0) return inner;
    Set(error, std::string("class ") + name + "." + nested + " not found");
    return nullptr;
}

const Il2CppMethod* Il2CppApi::FindMethod(Il2CppClass* cls, const MethodSpec& spec, std::string* error) const {
    if (!e_ || !cls) return nullptr;
    std::string others;
    void* iter = nullptr;
    while (const Il2CppMethod* m = e_->class_get_methods(cls, &iter)) {
        const char* name = e_->method_get_name(m);
        if (!name) continue;
        if (spec.prefix ? std::strncmp(name, spec.name, std::strlen(spec.name)) != 0 : std::strcmp(name, spec.name) != 0)
            continue;
        bool same = e_->method_get_param_count(m) == spec.params.size() &&
                    TypeName(e_->method_get_return_type(m)) == NormalizeTypeName(spec.returns);
        for (uint32_t i = 0; same && i < spec.params.size(); ++i)
            same = TypeName(e_->method_get_param(m, i)) == NormalizeTypeName(spec.params[i]);
        if (same) return m;
        others += (others.empty() ? "" : "; ") + Signature(m);
    }
    Set(error, "method " + ClassName(cls) + "." + spec.name +
                   (others.empty() ? " not found" : " has another signature: " + others));
    return nullptr;
}

void* Il2CppApi::MethodCode(const Il2CppMethod* method, std::string* error) const {
    void* code = nullptr;
    if (!method || !SafeRead(method, &code, sizeof(code)) || !ExecutableIn(module_, code)) {
        Set(error, std::string("method ") + (method ? e_->method_get_name(method) : "?") +
                       " has no compiled code in GameAssembly.dll");
        return nullptr;
    }
    return code;
}

int Il2CppApi::FieldOffset(Il2CppClass* cls, const char* name, const char* type, std::string* error) const {
    if (!e_ || !cls) return -1;
    const std::string where = "field " + ClassName(cls) + "." + name;
    Il2CppField* f = e_->class_get_field_from_name(cls, name);
    if (!f) {
        Set(error, where + " not found");
        return -1;
    }
    constexpr int kStatic = 0x10;  // FIELD_ATTRIBUTE_STATIC
    if (e_->field_get_flags(f) & kStatic) {
        Set(error, where + " is static");
        return -1;
    }
    const std::string got = TypeName(e_->field_get_type(f));
    if (type && got != NormalizeTypeName(type)) {
        Set(error, where + " is a " + got + ", not a " + type);
        return -1;
    }
    int offset = static_cast<int>(e_->field_get_offset(f));
    if (e_->class_is_valuetype(cls)) offset -= kObjectHeader;
    if (offset < 0 || offset > 0x100000) {
        Set(error, where + " has no usable offset");
        return -1;
    }
    return offset;
}

Il2CppClass* Il2CppApi::FieldClass(Il2CppClass* cls, const char* name) const {
    if (!e_ || !cls) return nullptr;
    Il2CppField* f = e_->class_get_field_from_name(cls, name);
    return f ? e_->class_from_type(e_->field_get_type(f)) : nullptr;
}

void* Il2CppApi::ResolveIcall(const char* name) const { return e_ ? e_->resolve_icall(name) : nullptr; }

std::string Il2CppApi::ClassName(Il2CppClass* cls) const {
    const char* n = e_ && cls ? e_->class_get_name(cls) : nullptr;
    return n ? n : "";
}

Il2CppClass* Il2CppApi::ClassOf(Il2CppObject* object) const {
    return e_ && object ? e_->object_get_class(object) : nullptr;
}

bool Il2CppApi::IsA(Il2CppObject* object, Il2CppClass* cls) const {
    if (!cls) return false;
    for (Il2CppClass* c = ClassOf(object); c; c = e_->class_get_parent(c))
        if (c == cls) return true;
    return false;
}

Il2CppObject* Il2CppApi::TypeObject(Il2CppClass* cls) const {
    return e_ && cls ? e_->type_get_object(e_->class_get_type(cls)) : nullptr;
}

bool Il2CppApi::Invoke(const Il2CppMethod* method, void* self, std::initializer_list<void*> args,
                       Il2CppObject** result, std::string* error) const {
    if (result) *result = nullptr;
    if (!e_ || !method) {
        Set(error, "no method");
        return false;
    }
    void* argv[8] = {};
    if (args.size() > 8) return false;
    size_t i = 0;
    for (void* a : args) argv[i++] = a;
    Il2CppObject* exc = nullptr;
    Il2CppObject* r = e_->runtime_invoke(method, self, args.size() ? argv : nullptr, &exc);
    if (exc) {
        char text[512] = {};
        e_->format_exception(exc, text, static_cast<int>(sizeof(text)) - 1);
        Set(error, std::string(e_->method_get_name(method)) + " threw " + text);
        return false;
    }
    if (result) *result = r;
    return true;
}

bool Il2CppApi::InvokeValue(const Il2CppMethod* method, void* self, std::initializer_list<void*> args, void* value,
                            size_t size, std::string* error) const {
    Il2CppObject* boxed = nullptr;
    if (!Invoke(method, self, args, &boxed, error)) return false;
    if (!boxed || !SafeRead(e_->object_unbox(boxed), value, size)) {
        Set(error, std::string(e_->method_get_name(method)) + " returned nothing");
        return false;
    }
    return true;
}

Il2CppObject* Il2CppApi::NewString(const char* utf8) const { return e_ ? e_->string_new(utf8) : nullptr; }

std::string Il2CppApi::StringText(Il2CppObject* string) const {
    if (!e_ || !string) return {};
    const int len = e_->string_length(string);
    const wchar_t* chars = e_->string_chars(string);
    if (len <= 0 || !chars) return {};
    const int n = WideCharToMultiByte(CP_UTF8, 0, chars, len, nullptr, 0, nullptr, nullptr);
    std::string s(static_cast<size_t>(n > 0 ? n : 0), '\0');
    if (n > 0) WideCharToMultiByte(CP_UTF8, 0, chars, len, s.data(), n, nullptr, nullptr);
    return s;
}

std::vector<Il2CppObject*> Il2CppApi::ListItems(Il2CppObject* list) const {
    std::vector<Il2CppObject*> items;
    Il2CppClass* cls = ClassOf(list);
    const int items_at = FieldOffset(cls, "_items", nullptr, nullptr);
    const int size_at = FieldOffset(cls, "_size", "System.Int32", nullptr);
    Il2CppObject* array = nullptr;
    int32_t size = 0;
    if (!SafeReadAt(list, items_at, &array) || !SafeReadAt(list, size_at, &size) || !array || size <= 0) return items;
    const uint32_t capacity = e_->array_length(array);
    const int first = static_cast<int>(e_->array_object_header_size());
    for (uint32_t i = 0; i < static_cast<uint32_t>(size) && i < capacity && i < 4096; ++i) {
        Il2CppObject* item = nullptr;
        SafeReadAt(array, first + static_cast<int>(i * sizeof(void*)), &item);
        items.push_back(item);
    }
    return items;
}

Il2CppObject* Il2CppApi::NewObject(Il2CppClass* cls) const { return e_ && cls ? e_->object_new(cls) : nullptr; }

uintptr_t Il2CppApi::NewHandle(Il2CppObject* object) const {
    return e_ && object ? e_->gchandle_new(object, false) : 0;
}
Il2CppObject* Il2CppApi::HandleTarget(uintptr_t handle) const {
    return e_ && handle ? e_->gchandle_get_target(handle) : nullptr;
}
void Il2CppApi::FreeHandle(uintptr_t handle) const {
    if (e_ && handle) e_->gchandle_free(handle);
}

void ManagedRef::Set(Il2CppObject* object) {
    Reset();
    handle_ = Il2CppApi::Get().NewHandle(object);
}
Il2CppObject* ManagedRef::Get() const { return Il2CppApi::Get().HandleTarget(handle_); }
void ManagedRef::Reset() {
    if (handle_) Il2CppApi::Get().FreeHandle(handle_);
    handle_ = 0;
}

std::string NormalizeTypeName(std::string name) {
    std::string out;
    for (size_t i = 0; i < name.size(); ++i) {
        if (name[i] == '`') {
            while (i + 1 < name.size() && name[i + 1] >= '0' && name[i + 1] <= '9') ++i;
        } else {
            out += name[i] == '+' || name[i] == '/' ? '.' : name[i];
        }
    }
    return out;
}

bool SafeRead(const void* from, void* to, size_t size) {
    __try {
        std::memcpy(to, from, size);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
}

}  // namespace sfg
