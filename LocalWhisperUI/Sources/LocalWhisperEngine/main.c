// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

// Local Whisper Engine: the Python service inside an executable of this app.
//
// Started as a plain "python", the service shows up as Python everywhere macOS
// names a process. This loads the same Python library into a program that
// carries the app's own name and signature instead.
//
// Usage: "Local Whisper Engine" <libpython> <venv python> <script> [arguments]

#include <dlfcn.h>
#include <libproc.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// macOS counts every program inside the app as the app, with its permissions.
// So this one runs only for the app: its parent has to be "Local Whisper" in
// the same folder.
static int started_by_app(void) {
    char mine[PROC_PIDPATHINFO_MAXSIZE], parent[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(getpid(), mine, sizeof(mine)) <= 0) return 0;
    if (proc_pidpath(getppid(), parent, sizeof(parent)) <= 0) return 0;
    char *name = strrchr(mine, '/');
    if (name == NULL) return 0;
    strcpy(name + 1, "Local Whisper"); // shorter than this program's own name
    return strcmp(mine, parent) == 0;
}

int main(int argc, char **argv) {
    if (!started_by_app()) {
        fprintf(stderr, "Local Whisper Engine is started by Local Whisper. Open the app instead.\n");
        return 77;
    }
    if (argc < 4) {
        fprintf(stderr, "usage: %s <libpython> <venv python> <script> [arguments]\n", argv[0]);
        return 64;
    }
    // The app ignores SIGTERM to shut down in order. Do not inherit that.
    signal(SIGTERM, SIG_DFL);

    void *library = dlopen(argv[1], RTLD_NOW | RTLD_GLOBAL);
    if (library == NULL) {
        fprintf(stderr, "Python could not be loaded: %s\n", dlerror());
        return 69;
    }
    int (*run)(int, char **) = (int (*)(int, char **))dlsym(library, "Py_BytesMain");
    if (run == NULL) {
        fprintf(stderr, "Python could not be started: %s\n", dlerror());
        return 69;
    }
    // Python reads this once at startup to find its virtual environment, and
    // removes it so programs it starts are not affected.
    setenv("__PYVENV_LAUNCHER__", argv[2], 1);
    argv[2] = argv[0];
    return run(argc - 2, argv + 2);
}
