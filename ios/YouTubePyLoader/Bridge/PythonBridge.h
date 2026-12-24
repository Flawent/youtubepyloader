// A tiny C layer between Swift and the embedded Python interpreter.
// Swift can't call Python's variadic C functions directly, so this file wraps
// the few calls the app needs. See PythonEngine.swift for how it's used.

#ifndef PythonBridge_h
#define PythonBridge_h

// Called from Python with a JSON progress event.
typedef void (*ytp_emit_fn)(const char *json);
// Called from Python to ask whether the user pressed cancel (1 = yes).
typedef int (*ytp_cancel_fn)(void);

// Start Python once. Returns 0 on success; otherwise sets *error_message
// (free it with ytp_free) and returns -1. Safe to call from any thread.
int ytp_initialize(const char *python_home, const char *app_path, const char *packages_path,
                   char **error_message);

// Call ytp_engine.<function>(json, emit, should_cancel) (run, probe, update or about)
// and return its JSON answer (free it with ytp_free). Blocks until it finishes;
// call it from a background thread.
char *ytp_call(const char *function, const char *json, ytp_emit_fn emit, ytp_cancel_fn should_cancel);

void ytp_free(char *pointer);

#endif
