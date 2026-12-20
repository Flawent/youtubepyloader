// Embeds Python following the CPython iOS guide:
// https://docs.python.org/3/using/ios.html#adding-python-to-an-ios-project

#if __has_include(<Python/Python.h>)
#include <Python/Python.h>
#else
#include <Python.h>  // desktop build, used only to test this file
#endif

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "PythonBridge.h"

static int initialized = 0;

static char *copy_string(const char *text) {
    size_t length = strlen(text) + 1;
    char *copy = malloc(length);
    if (copy) memcpy(copy, text, length);
    return copy;
}

static char *error_json(const char *message) {
    // Messages here never contain quotes or backslashes, so plain formatting is fine.
    char buffer[512];
    snprintf(buffer, sizeof(buffer), "{\"ok\": false, \"kind\": \"other\", \"message\": \"%s\"}", message);
    return copy_string(buffer);
}

// Put a folder at the front of sys.path. Done after start-up: before it, Python
// fills in its own search paths and would replace ours.
static int prepend_sys_path(const char *path) {
    PyObject *sys_path = PySys_GetObject("path");  // borrowed reference
    PyObject *item = PyUnicode_DecodeFSDefault(path);
    int result = (sys_path && item) ? PyList_Insert(sys_path, 0, item) : -1;
    Py_XDECREF(item);
    return result;
}

static int fail(char **error_message, const char *what, PyStatus status, PyConfig *config) {
    char buffer[512];
    snprintf(buffer, sizeof(buffer), "%s: %s", what, status.err_msg ? status.err_msg : "unknown error");
    if (error_message) *error_message = copy_string(buffer);
    if (config) PyConfig_Clear(config);
    return -1;
}

int ytp_initialize(const char *python_home, const char *app_path, const char *packages_path,
                   char **error_message) {
    if (initialized) return 0;

    PyPreConfig preconfig;
    PyConfig config;
    PyStatus status;

    setenv("NO_COLOR", "1", 1);
    PyPreConfig_InitIsolatedConfig(&preconfig);
    PyConfig_InitIsolatedConfig(&config);

    preconfig.utf8_mode = 1;
    config.buffered_stdio = 0;           // logs show up in Xcode right away
    config.write_bytecode = 0;           // the signed app bundle is read-only
    config.install_signal_handlers = 1;
#if defined(__APPLE__) && PY_VERSION_HEX >= 0x030E0000
    config.use_system_logger = 1;        // print() goes to the Xcode console
#endif

    status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) return fail(error_message, "Python pre-init failed", status, &config);

    wchar_t *home = Py_DecodeLocale(python_home, NULL);
    status = PyConfig_SetString(&config, &config.home, home);
    PyMem_RawFree(home);
    if (PyStatus_Exception(status)) return fail(error_message, "Setting PYTHONHOME failed", status, &config);

    status = PyConfig_Read(&config);
    if (PyStatus_Exception(status)) return fail(error_message, "Reading Python config failed", status, &config);

    status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) return fail(error_message, "Python init failed", status, NULL);

    // Our code (app) first, then the pip packages (app_packages: yt-dlp, plugins, certifi).
    if (prepend_sys_path(packages_path) != 0 || prepend_sys_path(app_path) != 0) {
        PyErr_Print();
        if (error_message) *error_message = copy_string("Adding app folders to sys.path failed");
        return -1;
    }

    // Release the GIL so any thread can run Python later with PyGILState_Ensure.
    PyEval_SaveThread();
    initialized = 1;
    return 0;
}

static char *result_as_string(PyObject *result) {
    if (!result || !PyUnicode_Check(result)) return NULL;
    const char *text = PyUnicode_AsUTF8(result);
    return text ? copy_string(text) : NULL;
}

char *ytp_run_job(const char *job_json, ytp_emit_fn emit, ytp_cancel_fn should_cancel) {
    if (!initialized) return error_json("Python is not initialized");

    PyGILState_STATE gil = PyGILState_Ensure();
    char *answer = NULL;

    PyObject *module = PyImport_ImportModule("ytp_engine");
    if (module) {
        PyObject *result = PyObject_CallMethod(
            module, "run", "sKK", job_json,
            (unsigned long long)(uintptr_t)emit, (unsigned long long)(uintptr_t)should_cancel);
        answer = result_as_string(result);
        Py_XDECREF(result);
        Py_DECREF(module);
    }
    if (!answer) {
        PyErr_Print();  // details go to the Xcode console
        answer = error_json("The download engine crashed, see the Xcode console");
    }

    PyGILState_Release(gil);
    return answer;
}

char *ytp_engine_version(void) {
    if (!initialized) return copy_string("?");
    PyGILState_STATE gil = PyGILState_Ensure();
    char *answer = NULL;
    PyObject *module = PyImport_ImportModule("ytp_engine");
    if (module) {
        PyObject *result = PyObject_CallMethod(module, "version", NULL);
        answer = result_as_string(result);
        Py_XDECREF(result);
        Py_DECREF(module);
    }
    if (!answer) {
        PyErr_Clear();
        answer = copy_string("?");
    }
    PyGILState_Release(gil);
    return answer;
}

void ytp_free(char *pointer) {
    free(pointer);
}
