#import "FDPython.h"
#import <JavaScriptCore/JavaScriptCore.h>
#include <Python/Python.h>
#include <stdlib.h>
#include <string.h>

static FDPythonEventHandler gHandler;
static NSMutableSet<NSString *> *gCancelled;
static NSLock *gLock;
static NSString *gStartError;

#pragma mark - C callbacks for Python (ctypes)

static void fd_emit(const char *json) {
    if (!json) return;
    NSString *string = [NSString stringWithUTF8String:json];
    [gLock lock];
    FDPythonEventHandler handler = gHandler;
    [gLock unlock];
    if (handler && string) handler(string);
}

static int fd_is_cancelled(const char *jobId) {
    if (!jobId) return 0;
    NSString *job = [NSString stringWithUTF8String:jobId];
    [gLock lock];
    BOOL cancelled = [gCancelled containsObject:job];
    [gLock unlock];
    return cancelled ? 1 : 0;
}

static char *fd_eval_js(const char *code) {
    @autoreleasepool {
        NSString *source = code ? [NSString stringWithUTF8String:code] : @"";
        NSString *result = [FDPython evaluateJavaScript:source ?: @""];
        return strdup(result.UTF8String ?: "");
    }
}

static void fd_free(void *pointer) {
    free(pointer);
}

@implementation FDPython

+ (void)initialize {
    if (self == [FDPython class]) {
        gLock = [NSLock new];
        gCancelled = [NSMutableSet new];
    }
}

+ (void)setEventHandler:(FDPythonEventHandler)handler {
    [gLock lock];
    gHandler = [handler copy];
    [gLock unlock];
}

+ (NSString *)evaluateJavaScript:(NSString *)code {
    JSContext *context = [[JSContext alloc] init];
    NSMutableString *output = [NSMutableString string];
    __block NSString *exception = nil;
    context.exceptionHandler = ^(JSContext *ctx, JSValue *value) {
        if (!exception) exception = [value toString] ?: @"JavaScript exception";
    };
    JSValue *console = [JSValue valueWithNewObjectInContext:context];
    console[@"log"] = ^{
        NSArray<JSValue *> *args = [JSContext currentArguments];
        NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:args.count];
        for (JSValue *arg in args) [parts addObject:[arg toString] ?: @""];
        [output appendString:[parts componentsJoinedByString:@" "]];
        [output appendString:@"\n"];
    };
    console[@"error"] = ^{};
    console[@"warn"] = ^{};
    context[@"console"] = console;
    [context evaluateScript:code];
    if (exception) return [@"ERROR:" stringByAppendingString:exception];
    return output;
}

+ (NSString *)start {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gStartError = [self startInterpreter];
    });
    return gStartError;
}

+ (NSString *)startInterpreter {
    NSString *resourcePath = [[NSBundle mainBundle] resourcePath];
    NSString *home = [resourcePath stringByAppendingPathComponent:@"python"];
    NSString *appPath = [resourcePath stringByAppendingPathComponent:@"app"];

    PyPreConfig preconfig;
    PyConfig config;
    PyStatus status;

    PyPreConfig_InitIsolatedConfig(&preconfig);
    PyConfig_InitIsolatedConfig(&config);
    preconfig.utf8_mode = 1;
    config.buffered_stdio = 0;
    config.write_bytecode = 0;      // бандл подписан — писать .pyc нельзя
    config.install_signal_handlers = 0;
    config.use_system_logger = 1;

    status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) {
        PyConfig_Clear(&config);
        return [NSString stringWithFormat:@"Python pre-init: %s", status.err_msg ?: "?"];
    }

    wchar_t *wHome = Py_DecodeLocale(home.UTF8String, NULL);
    status = PyConfig_SetString(&config, &config.home, wHome);
    PyMem_RawFree(wHome);
    if (PyStatus_Exception(status)) {
        PyConfig_Clear(&config);
        return [NSString stringWithFormat:@"Python home: %s", status.err_msg ?: "?"];
    }

    status = PyConfig_Read(&config);
    if (PyStatus_Exception(status)) {
        PyConfig_Clear(&config);
        return [NSString stringWithFormat:@"Python config: %s", status.err_msg ?: "?"];
    }

    wchar_t *wApp = Py_DecodeLocale(appPath.UTF8String, NULL);
    status = PyWideStringList_Insert(&config.module_search_paths, 0, wApp);
    PyMem_RawFree(wApp);
    if (PyStatus_Exception(status)) {
        PyConfig_Clear(&config);
        return @"Python: не удалось добавить путь приложения";
    }

    status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) {
        return [NSString stringWithFormat:@"Python init: %s", status.err_msg ?: "?"];
    }

    NSString *cacheDir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
                          stringByAppendingPathComponent:@"yt-dlp"];
    NSString *error = nil;
    PyObject *module = PyImport_ImportModule("fd_bridge");
    if (module) {
        PyObject *result = PyObject_CallMethod(module, "init", "KKKKs",
                                               (unsigned long long)(uintptr_t)&fd_emit,
                                               (unsigned long long)(uintptr_t)&fd_is_cancelled,
                                               (unsigned long long)(uintptr_t)&fd_eval_js,
                                               (unsigned long long)(uintptr_t)&fd_free,
                                               cacheDir.UTF8String);
        if (!result) {
            error = [self currentPythonError] ?: @"fd_bridge.init failed";
        }
        Py_XDECREF(result);
        Py_DECREF(module);
    } else {
        error = [self currentPythonError] ?: @"Не удалось загрузить fd_bridge";
    }

    // Отпускаем GIL: дальше задания берут его через PyGILState_Ensure.
    PyEval_SaveThread();
    return error;
}

/// Текст текущего исключения Python (вызывать с удерживаемым GIL).
+ (NSString *)currentPythonError {
    PyObject *exc = PyErr_GetRaisedException();
    if (!exc) return nil;
    PyObject *text = PyObject_Str(exc);
    NSString *message = nil;
    if (text) {
        const char *utf8 = PyUnicode_AsUTF8(text);
        if (utf8) message = [NSString stringWithUTF8String:utf8];
        Py_DECREF(text);
    }
    Py_DECREF(exc);
    PyErr_Clear();
    return message;
}

+ (void)runJob:(NSString *)jobId request:(NSString *)json {
    NSString *startError = [self start];
    if (startError) {
        NSDictionary *payload = @{@"job": jobId, @"event": @"error",
                                  @"message": [@"Встроенный движок не запустился: " stringByAppendingString:startError]};
        NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
        fd_emit([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);
        return;
    }

    PyGILState_STATE gil = PyGILState_Ensure();
    PyObject *module = PyImport_ImportModule("fd_bridge");
    PyObject *result = module ? PyObject_CallMethod(module, "run", "ss", jobId.UTF8String, json.UTF8String) : NULL;
    if (!result) {
        NSString *message = [self currentPythonError] ?: @"Ошибка Python";
        NSDictionary *payload = @{@"job": jobId, @"event": @"error", @"message": message};
        NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
        fd_emit([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);
    }
    Py_XDECREF(result);
    Py_XDECREF(module);
    PyGILState_Release(gil);

    [gLock lock];
    [gCancelled removeObject:jobId];
    [gLock unlock];
}

+ (void)cancelJob:(NSString *)jobId {
    [gLock lock];
    [gCancelled addObject:jobId];
    [gLock unlock];
}

@end
