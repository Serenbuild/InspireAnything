import AppKit

#if SELF_TEST
Prefs.store = UserDefaults(suiteName: "com.serenbuild.InspireAnything.selftest")!
Prefs.store.removePersistentDomain(forName: "com.serenbuild.InspireAnything.selftest")
SelfTest.main()
#else
let app = NSApplication.shared
app.delegate = App.shared
app.run()
#endif
