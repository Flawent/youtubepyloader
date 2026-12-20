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

// Run ytp_engine.run(job_json) and return its JSON answer (free it with ytp_free).
// Blocks until the download finishes; call it from a background thread.
char *ytp_run_job(const char *job_json, ytp_emit_fn emit, ytp_cancel_fn should_cancel);

// yt-dlp's version, for the about line (free it with ytp_free).
char *ytp_engine_version(void);

void ytp_free(char *pointer);

#endif
