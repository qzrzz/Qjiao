import Foundation

/** 通用项目任务分组的展示差异。 */
struct UniversalTasksSectionConfiguration {
    let title: String
    let emptyText: String
    let missingToolText: String?
    let isToolInstalled: Bool

    /** Gradle 任务由项目 wrapper 驱动，不额外检查全局命令。 */
    static var gradle: Self {
        Self(
            title: L10n.t("GRADLE TASKS"),
            emptyText: "No Gradle tasks found",
            missingToolText: nil,
            isToolInstalled: true
        )
    }

    /** Justfile 任务展示配置。 */
    static var just: Self {
        Self(
            title: L10n.t("JUSTFILE"),
            emptyText: "No tasks in Justfile",
            missingToolText: "Install just to run tasks",
            isToolInstalled: JustToolChecker.isJustInstalled
        )
    }

    /** Cargo 任务展示配置。 */
    static var cargo: Self {
        Self(
            title: L10n.t("CARGO"),
            emptyText: "No Cargo tasks",
            missingToolText: "Install Rust/Cargo to run tasks",
            isToolInstalled: CargoToolChecker.isCargoInstalled
        )
    }

    /** CMake 任务展示配置。 */
    static var cmake: Self {
        Self(
            title: L10n.t("CMAKE TASKS"),
            emptyText: "No CMake tasks",
            missingToolText: "Install CMake to run tasks",
            isToolInstalled: CMakeToolChecker.isCMakeInstalled
        )
    }

    /** Makefile 任务展示配置。 */
    static var makefile: Self {
        Self(
            title: L10n.t("MAKEFILE"),
            emptyText: "No Makefile tasks",
            missingToolText: "Install make to run tasks",
            isToolInstalled: MakeToolChecker.isMakeInstalled
        )
    }
}

