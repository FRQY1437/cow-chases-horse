/*
 * Windows x64 XInput -> Godot GDExtension bridge.
 * Exact C interface header was dumped from the bundled Godot 4.7.2 engine.
 * No SDL calls, Input injection, device configuration, helper processes,
 * Python runtime or third-party runtime DLLs are used by this code.
 * Vibration always addresses a real XInput slot; a native wall-clock watchdog
 * stops each bounded pulse even if Godot pauses, time_scale is zero or stalls.
 */
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0602
#endif
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gdextension_interface.h"

#ifndef LOAD_LIBRARY_SEARCH_SYSTEM32
#define LOAD_LIBRARY_SEARCH_SYSTEM32 0x00000800
#endif
#if !defined(_WIN64)
#error This bridge supports Windows x64 only.
#endif

typedef struct { WORD buttons; BYTE lt, rt; SHORT lx, ly, rx, ry; } BridgeGamepad;
typedef struct { DWORD packet; BridgeGamepad gamepad; } BridgeState;
typedef struct { WORD left, right; } BridgeVibration;
typedef DWORD (WINAPI *BridgeGetState)(DWORD, BridgeState *);
typedef DWORD (WINAPI *BridgeSetState)(DWORD, BridgeVibration *);
_Static_assert(sizeof(BridgeGamepad) == 12, "XINPUT_GAMEPAD ABI mismatch");
_Static_assert(sizeof(BridgeState) == 16, "XINPUT_STATE ABI mismatch");
_Static_assert(sizeof(BridgeVibration) == 4, "XINPUT_VIBRATION ABI mismatch");
_Static_assert(sizeof(void *) == 8, "Godot String ABI requires Windows x64");

typedef union { uint64_t aligned; unsigned char bytes[8]; } GodotStringStorage;
typedef struct { GDExtensionObjectPtr object; } BridgeInstance;
static GDExtensionClassLibraryPtr library;
static GDExtensionInterfaceStringNameNewWithUtf8Chars sn_new;
static GDExtensionInterfaceStringNewWithUtf8Chars string_new;
static GDExtensionInterfaceClassdbConstructObject construct_object;
static GDExtensionInterfaceObjectSetInstance set_instance;
static GDExtensionInterfaceClassdbRegisterExtensionClass2 register_class;
static GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method;
static GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class;
static GDExtensionInterfaceVariantDestroy variant_destroy;
static GDExtensionInterfaceVariantNewNil variant_new_nil;
static GDExtensionInterfaceVariantGetType variant_get_type;
static GDExtensionVariantFromTypeConstructorFunc variant_from_string, variant_from_int;
static GDExtensionTypeFromVariantConstructorFunc variant_to_int, variant_to_float;
static GDExtensionPtrDestructor string_destroy, sn_destroy;
static GodotStringStorage class_name, parent_name, poll_name, vibrate_name, stop_name;
static GodotStringStorage arg_names[4], empty_name, empty_hint;
static HMODULE xinput_module;
static BridgeGetState xinput_get_state;
static BridgeSetState xinput_set_state;
static DWORD loader_error;
static int initialized;
static CRITICAL_SECTION vibration_lock;
static HANDLE watchdog_event, watchdog_thread;
static volatile LONG watchdog_quit;
static ULONGLONG deadlines[4];
static int lock_initialized;

/* Only slots this bridge started are stopped; never buzz or disturb all pads. */
static void stop_owned_locked(void) {
    BridgeVibration zero = {0, 0};
    for (DWORD slot = 0; slot < 4; ++slot) {
        if (deadlines[slot] && xinput_set_state) xinput_set_state(slot, &zero);
        deadlines[slot] = 0;
    }
}
static DWORD WINAPI watchdog_main(LPVOID unused) {
    (void)unused;
    while (!InterlockedCompareExchange(&watchdog_quit, 0, 0)) {
        WaitForSingleObject(watchdog_event, 5);
        EnterCriticalSection(&vibration_lock);
        ULONGLONG now = GetTickCount64();
        BridgeVibration zero = {0, 0};
        for (DWORD slot = 0; slot < 4; ++slot) {
            if (deadlines[slot] && now >= deadlines[slot]) {
                xinput_set_state(slot, &zero);
                deadlines[slot] = 0;
            }
        }
        LeaveCriticalSection(&vibration_lock);
    }
    return 0;
}
static double bounded_amplitude(double value) {
    /* NaN fails value >= 0. Upper bound is a second safety ceiling. */
    if (!(value >= 0.0)) return 0.0;
    return value > 0.4 ? 0.4 : value;
}
static int64_t vibrate_slot(int64_t slot, double weak, double strong, int64_t duration) {
    if (slot < 0 || slot > 3) return ERROR_BAD_ARGUMENTS;
    if (!xinput_set_state || !watchdog_thread) return ERROR_NOT_SUPPORTED;
    weak = bounded_amplitude(weak);
    strong = bounded_amplitude(strong);
    if (duration < 0) duration = 0;
    if (duration > 300) duration = 300;
    BridgeVibration motors = {0, 0};
    if (duration > 0) {
        motors.left = (WORD)(strong * 65535.0);
        motors.right = (WORD)(weak * 65535.0);
    }
    EnterCriticalSection(&vibration_lock);
    DWORD status = xinput_set_state((DWORD)slot, &motors);
    deadlines[slot] = status == ERROR_SUCCESS && (motors.left || motors.right)
        ? GetTickCount64() + (ULONGLONG)duration : 0;
    LeaveCriticalSection(&vibration_lock);
    SetEvent(watchdog_event);
    return status;
}
static int64_t stop_owned(void) {
    if (!lock_initialized) return ERROR_NOT_SUPPORTED;
    EnterCriticalSection(&vibration_lock);
    stop_owned_locked();
    LeaveCriticalSection(&vibration_lock);
    return ERROR_SUCCESS;
}

static void json_poll(char *buffer, size_t capacity) {
    int used = snprintf(buffer, capacity,
        "{\"version\":2,\"backend\":\"xinput1_4\",\"available\":%s,"
        "\"vibration_available\":%s,\"loader_error\":%lu,\"states\":[",
        xinput_get_state ? "true" : "false",
        xinput_set_state && watchdog_thread ? "true" : "false", (unsigned long)loader_error);
    for (DWORD index = 0; index < 4 && used >= 0 && (size_t)used < capacity; ++index) {
        BridgeState state;
        memset(&state, 0, sizeof(state));
        DWORD status = xinput_get_state ? xinput_get_state(index, &state)
            : (loader_error ? loader_error : ERROR_PROC_NOT_FOUND);
        if (status != ERROR_SUCCESS) memset(&state, 0, sizeof(state));
        int wrote = snprintf(buffer + used, capacity - (size_t)used,
            "%s{\"index\":%lu,\"status\":%lu,\"connected\":%s,"
            "\"packet\":%lu,\"buttons\":%u,\"lx\":%d,\"ly\":%d,"
            "\"rx\":%d,\"ry\":%d,\"lt\":%u,\"rt\":%u}",
            index ? "," : "", (unsigned long)index, (unsigned long)status,
            status == ERROR_SUCCESS ? "true" : "false",
            (unsigned long)state.packet, (unsigned)state.gamepad.buttons,
            (int)state.gamepad.lx, (int)state.gamepad.ly,
            (int)state.gamepad.rx, (int)state.gamepad.ry,
            (unsigned)state.gamepad.lt, (unsigned)state.gamepad.rt);
        if (wrote < 0 || (size_t)wrote >= capacity - (size_t)used) { used = -1; break; }
        used += wrote;
    }
    if (used >= 0 && (size_t)used + 3 <= capacity) memcpy(buffer + used, "]}", 3);
    else snprintf(buffer, capacity,
        "{\"version\":2,\"backend\":\"xinput1_4\",\"available\":false,"
        "\"vibration_available\":false,\"loader_error\":122,\"states\":[]}");
}
static GDExtensionObjectPtr bridge_create(void *userdata) {
    (void)userdata;
    BridgeInstance *instance = (BridgeInstance *)calloc(1, sizeof(*instance));
    if (!instance) return NULL;
    instance->object = construct_object(&parent_name);
    if (!instance->object) { free(instance); return NULL; }
    set_instance(instance->object, &class_name, instance);
    return instance->object;
}
static void bridge_free(void *userdata, GDExtensionClassInstancePtr instance) {
    (void)userdata;
    stop_owned();
    free(instance);
}
static void poll_call(void *userdata, GDExtensionClassInstancePtr instance,
        const GDExtensionConstVariantPtr *arguments, GDExtensionInt argument_count,
        GDExtensionVariantPtr result, GDExtensionCallError *error) {
    (void)userdata; (void)instance; (void)arguments;
    error->error = GDEXTENSION_CALL_OK; error->argument = 0; error->expected = 0;
    variant_destroy(result);
    if (argument_count != 0) {
        error->error = GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
        variant_new_nil(result); return;
    }
    char json[2048];
    GodotStringStorage temporary;
    json_poll(json, sizeof(json));
    string_new(&temporary, json);
    variant_from_string(result, &temporary);
    string_destroy(&temporary);
}
static void poll_ptrcall(void *userdata, GDExtensionClassInstancePtr instance,
        const GDExtensionConstTypePtr *arguments, GDExtensionTypePtr result) {
    (void)userdata; (void)instance; (void)arguments;
    char json[2048];
    json_poll(json, sizeof(json));
    string_destroy(result); string_new(result, json);
}
static void int_call(void *userdata, GDExtensionClassInstancePtr instance,
        const GDExtensionConstVariantPtr *arguments, GDExtensionInt count,
        GDExtensionVariantPtr result, GDExtensionCallError *error) {
    (void)instance;
    int is_vibrate = userdata != NULL;
    int expected = is_vibrate ? 4 : 0;
    error->error = GDEXTENSION_CALL_OK; error->argument = 0; error->expected = 0;
    variant_destroy(result);
    if (count != expected) {
        error->error = count < expected ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS
            : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
        error->expected = expected; variant_new_nil(result); return;
    }
    int64_t status;
    if (is_vibrate) {
        int64_t slot, duration;
        double weak, strong;
        for (int i = 0; i < 4; ++i) {
            GDExtensionVariantType actual = variant_get_type(arguments[i]);
            GDExtensionVariantType wanted = i == 0 || i == 3
                ? GDEXTENSION_VARIANT_TYPE_INT : GDEXTENSION_VARIANT_TYPE_FLOAT;
            if (actual != wanted && !(wanted == GDEXTENSION_VARIANT_TYPE_FLOAT
                    && actual == GDEXTENSION_VARIANT_TYPE_INT)) {
                error->error = GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;
                error->argument = i; error->expected = wanted;
                variant_new_nil(result); return;
            }
        }
        variant_to_int(&slot, (GDExtensionVariantPtr)arguments[0]);
        variant_to_float(&weak, (GDExtensionVariantPtr)arguments[1]);
        variant_to_float(&strong, (GDExtensionVariantPtr)arguments[2]);
        variant_to_int(&duration, (GDExtensionVariantPtr)arguments[3]);
        status = vibrate_slot(slot, weak, strong, duration);
    } else status = stop_owned();
    variant_from_int(result, &status);
}
static void vibrate_ptrcall(void *userdata, GDExtensionClassInstancePtr instance,
        const GDExtensionConstTypePtr *arguments, GDExtensionTypePtr result) {
    (void)userdata; (void)instance;
    *(int64_t *)result = vibrate_slot(*(const int64_t *)arguments[0],
        *(const double *)arguments[1], *(const double *)arguments[2],
        *(const int64_t *)arguments[3]);
}
static void stop_ptrcall(void *userdata, GDExtensionClassInstancePtr instance,
        const GDExtensionConstTypePtr *arguments, GDExtensionTypePtr result) {
    (void)userdata; (void)instance; (void)arguments;
    *(int64_t *)result = stop_owned();
}
static void initialize(void *userdata, GDExtensionInitializationLevel level) {
    (void)userdata;
    if (level != GDEXTENSION_INITIALIZATION_SCENE || initialized) return;
    sn_new(&class_name, "XInputBridge"); sn_new(&parent_name, "RefCounted");
    sn_new(&poll_name, "poll"); sn_new(&vibrate_name, "vibrate"); sn_new(&stop_name, "stop_all");
    const char *names[4] = {"slot", "weak", "strong", "duration_ms"};
    for (int i = 0; i < 4; ++i) sn_new(&arg_names[i], names[i]);
    sn_new(&empty_name, ""); string_new(&empty_hint, "");
    xinput_module = LoadLibraryExW(L"XInput1_4.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!xinput_module) loader_error = GetLastError();
    else {
        xinput_get_state = (BridgeGetState)GetProcAddress(xinput_module, "XInputGetState");
        xinput_set_state = (BridgeSetState)GetProcAddress(xinput_module, "XInputSetState");
        if (!xinput_get_state) loader_error = GetLastError();
    }
    if (xinput_set_state) {
        InitializeCriticalSection(&vibration_lock); lock_initialized = 1;
        watchdog_event = CreateEventW(NULL, FALSE, FALSE, NULL);
        if (watchdog_event) watchdog_thread = CreateThread(NULL, 0, watchdog_main, NULL, 0, NULL);
    }
    GDExtensionClassCreationInfo2 creation;
    memset(&creation, 0, sizeof(creation)); creation.is_exposed = 1;
    creation.create_instance_func = bridge_create; creation.free_instance_func = bridge_free;
    register_class(library, &class_name, &parent_name, &creation);
    GDExtensionPropertyInfo return_info;
    memset(&return_info, 0, sizeof(return_info)); return_info.type = GDEXTENSION_VARIANT_TYPE_STRING;
    return_info.name = &empty_name; return_info.class_name = &empty_name;
    return_info.hint_string = &empty_hint; return_info.usage = 6;
    GDExtensionClassMethodInfo method;
    memset(&method, 0, sizeof(method)); method.name = &poll_name;
    method.call_func = poll_call; method.ptrcall_func = poll_ptrcall;
    method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL;
    method.has_return_value = 1; method.return_value_info = &return_info;
    register_method(library, &class_name, &method);
    GDExtensionPropertyInfo arguments[4];
    GDExtensionClassMethodArgumentMetadata metadata[4];
    memset(arguments, 0, sizeof(arguments));
    for (int i = 0; i < 4; ++i) {
        arguments[i].type = i == 0 || i == 3 ? GDEXTENSION_VARIANT_TYPE_INT : GDEXTENSION_VARIANT_TYPE_FLOAT;
        arguments[i].name = &arg_names[i]; arguments[i].class_name = &empty_name;
        arguments[i].hint_string = &empty_hint; arguments[i].usage = 6;
        metadata[i] = i == 0 || i == 3 ? GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64
            : GDEXTENSION_METHOD_ARGUMENT_METADATA_REAL_IS_DOUBLE;
    }
    return_info.type = GDEXTENSION_VARIANT_TYPE_INT;
    method.name = &vibrate_name; method.method_userdata = (void *)1;
    method.call_func = int_call; method.ptrcall_func = vibrate_ptrcall;
    method.return_value_metadata = GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64;
    method.argument_count = 4; method.arguments_info = arguments; method.arguments_metadata = metadata;
    register_method(library, &class_name, &method);
    method.name = &stop_name; method.method_userdata = NULL; method.ptrcall_func = stop_ptrcall;
    method.argument_count = 0; method.arguments_info = NULL; method.arguments_metadata = NULL;
    register_method(library, &class_name, &method);
    initialized = 1;
}
static void deinitialize(void *userdata, GDExtensionInitializationLevel level) {
    (void)userdata;
    if (level != GDEXTENSION_INITIALIZATION_SCENE || !initialized) return;
    stop_owned();
    if (watchdog_thread) {
        InterlockedExchange(&watchdog_quit, 1); SetEvent(watchdog_event);
        WaitForSingleObject(watchdog_thread, INFINITE); CloseHandle(watchdog_thread);
    }
    if (watchdog_event) CloseHandle(watchdog_event);
    watchdog_thread = NULL; watchdog_event = NULL; watchdog_quit = 0;
    if (lock_initialized) DeleteCriticalSection(&vibration_lock);
    lock_initialized = 0;
    unregister_class(library, &class_name);
    string_destroy(&empty_hint); sn_destroy(&empty_name);
    for (int i = 0; i < 4; ++i) sn_destroy(&arg_names[i]);
    sn_destroy(&stop_name); sn_destroy(&vibrate_name); sn_destroy(&poll_name);
    sn_destroy(&parent_name); sn_destroy(&class_name);
    xinput_get_state = NULL; xinput_set_state = NULL;
    if (xinput_module) FreeLibrary(xinput_module);
    xinput_module = NULL; initialized = 0;
}
__declspec(dllexport) GDExtensionBool xinput_bridge_init(
        GDExtensionInterfaceGetProcAddress get_proc,
        GDExtensionClassLibraryPtr extension_library, GDExtensionInitialization *initialization) {
    library = extension_library;
#define LOAD_API(variable, type, name) variable = (type)get_proc(name); if (!variable) return 0
    LOAD_API(sn_new, GDExtensionInterfaceStringNameNewWithUtf8Chars, "string_name_new_with_utf8_chars");
    LOAD_API(string_new, GDExtensionInterfaceStringNewWithUtf8Chars, "string_new_with_utf8_chars");
    LOAD_API(construct_object, GDExtensionInterfaceClassdbConstructObject, "classdb_construct_object");
    LOAD_API(set_instance, GDExtensionInterfaceObjectSetInstance, "object_set_instance");
    LOAD_API(register_class, GDExtensionInterfaceClassdbRegisterExtensionClass2, "classdb_register_extension_class2");
    LOAD_API(register_method, GDExtensionInterfaceClassdbRegisterExtensionClassMethod, "classdb_register_extension_class_method");
    LOAD_API(unregister_class, GDExtensionInterfaceClassdbUnregisterExtensionClass, "classdb_unregister_extension_class");
    LOAD_API(variant_destroy, GDExtensionInterfaceVariantDestroy, "variant_destroy");
    LOAD_API(variant_new_nil, GDExtensionInterfaceVariantNewNil, "variant_new_nil");
    LOAD_API(variant_get_type, GDExtensionInterfaceVariantGetType, "variant_get_type");
    GDExtensionInterfaceGetVariantFromTypeConstructor get_from;
    GDExtensionInterfaceGetVariantToTypeConstructor get_to;
    GDExtensionInterfaceVariantGetPtrDestructor get_destructor;
    LOAD_API(get_from, GDExtensionInterfaceGetVariantFromTypeConstructor, "get_variant_from_type_constructor");
    LOAD_API(get_to, GDExtensionInterfaceGetVariantToTypeConstructor, "get_variant_to_type_constructor");
    LOAD_API(get_destructor, GDExtensionInterfaceVariantGetPtrDestructor, "variant_get_ptr_destructor");
#undef LOAD_API
    variant_from_string = get_from(GDEXTENSION_VARIANT_TYPE_STRING);
    variant_from_int = get_from(GDEXTENSION_VARIANT_TYPE_INT);
    variant_to_int = get_to(GDEXTENSION_VARIANT_TYPE_INT);
    variant_to_float = get_to(GDEXTENSION_VARIANT_TYPE_FLOAT);
    string_destroy = get_destructor(GDEXTENSION_VARIANT_TYPE_STRING);
    sn_destroy = get_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    if (!variant_from_string || !variant_from_int || !variant_to_int || !variant_to_float
            || !string_destroy || !sn_destroy) return 0;
    initialization->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
    initialization->userdata = NULL; initialization->initialize = initialize;
    initialization->deinitialize = deinitialize;
    return 1;
}
