// Выполняет JS из stdin в JavaScriptCore так же, как FDPython.evaluateJavaScript на iOS.
import Foundation
import JavaScriptCore

let code = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
let context = JSContext()!
var output = ""
var exception: String?
context.exceptionHandler = { _, value in
    if exception == nil { exception = value?.toString() ?? "exception" }
}
let log: @convention(block) () -> Void = {
    let args = (JSContext.currentArguments() as? [JSValue]) ?? []
    output += args.map { $0.toString() ?? "" }.joined(separator: " ") + "\n"
}
let silent: @convention(block) () -> Void = {}
let console = JSValue(newObjectIn: context)!
console.setObject(log, forKeyedSubscript: "log" as NSString)
console.setObject(silent, forKeyedSubscript: "error" as NSString)
console.setObject(silent, forKeyedSubscript: "warn" as NSString)
context.setObject(console, forKeyedSubscript: "console" as NSString)
context.evaluateScript(code)
if let exception {
    FileHandle.standardError.write(Data(exception.utf8))
    exit(1)
}
FileHandle.standardOutput.write(Data(output.utf8))
