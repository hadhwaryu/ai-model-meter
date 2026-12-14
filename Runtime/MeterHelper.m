#import <Foundation/Foundation.h>
#include <Python.h>

static void check(PyStatus status) {
    if (PyStatus_Exception(status)) Py_ExitStatusException(status);
}

// Resolve everything relative to this app, including after a Finder move.
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) return 64;
        NSString *name = [NSString stringWithUTF8String:argv[1]];
        if (![@[@"check-usage", @"monthly", @"host", @"install"] containsObject:name]) return 64;
        NSBundle *bundle = NSBundle.mainBundle;
        NSString *script = [bundle pathForResource:name ofType:@"py"];
        NSString *library = [bundle pathForResource:@"stdlib" ofType:@"zip"];
        NSString *frameworks = bundle.privateFrameworksPath;
        if (!script || !library || !frameworks) return 66;

        PyConfig config;
        PyConfig_InitIsolatedConfig(&config);
        config.site_import = 0;
        config.write_bytecode = 0;
        config.parse_argv = 0;
        config.module_search_paths_set = 1;
        for (NSString *path in @[frameworks, library]) {
            wchar_t *entry = Py_DecodeLocale(path.fileSystemRepresentation, NULL);
            if (!entry) return 70;
            check(PyWideStringList_Append(&config.module_search_paths, entry));
            PyMem_RawFree(entry);
        }
        argv[1] = (char *)script.fileSystemRepresentation;
        check(PyConfig_SetBytesArgv(&config, argc - 1, argv + 1));
        check(PyConfig_SetBytesString(&config, &config.run_filename, argv[1]));
        check(Py_InitializeFromConfig(&config));
        PyConfig_Clear(&config);
        return Py_RunMain();
    }
}
