/// 앱에 들어가는 모듈 목록. 새 모듈은 여기에 한 줄을 추가한다.
/// 이 순서가 처음 실행했을 때의 탭 순서다.
func makeModules(notices: NoticeCenter) -> [any NotchModule] {
    let scripts = ScriptLibrary()
    let activity = ActivityLog()
    let shelf = ShelfModule.withTools(notices: notices)
    return [
        HomeModule(),
        MediaModule(),
        shelf,
        ClipboardModule(notices: notices),
        TimerModule(notices: notices, activity: activity),
        NotesModule(notices: notices),
        CalendarModule(notices: notices),
        MirrorModule(notices: notices),
        TasksModule(activity: activity),
        SystemModule(notices: notices),
        AudioModule(notices: notices),
        WorkspaceModule(notices: notices, scripts: scripts),
        DeveloperModule(notices: notices),
        ResearchModule(notices: notices),
        UsageModule(notices: notices, log: activity),
        LifeModule(notices: notices),
        AutomationModule(notices: notices, scripts: scripts, tidy: shelf.tidy),
    ]
}
