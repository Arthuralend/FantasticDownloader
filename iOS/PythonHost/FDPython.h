#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^FDPythonEventHandler)(NSString *json);

/// Встроенный интерпретатор Python с yt-dlp.
@interface FDPython : NSObject

/// Обработчик событий от fd_bridge (вызывается из фоновых потоков).
+ (void)setEventHandler:(FDPythonEventHandler)handler;

/// Запускает интерпретатор (однократно). Возвращает текст ошибки или nil.
+ (nullable NSString *)start;

/// Выполняет задание (блокирует текущий поток до завершения).
+ (void)runJob:(NSString *)jobId request:(NSString *)json;

/// Помечает задание отменённым — fd_bridge прервёт загрузку.
+ (void)cancelJob:(NSString *)jobId;

/// Выполняет JS через JavaScriptCore, возвращает то, что скрипт вывел в console.log.
+ (NSString *)evaluateJavaScript:(NSString *)code;

@end

NS_ASSUME_NONNULL_END
