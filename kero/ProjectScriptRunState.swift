// 原生任务面板与执行引擎共用的运行模式、状态；不依赖界面框架。

public enum UniversalScriptRunMode: Equatable {
    case normal
    case withTime
    case withInspect
    case withProf
    case custom(prefix: String)
}

public enum UniversalScriptStatus: Equatable {
    case idle
    case running
    case stopping
}

