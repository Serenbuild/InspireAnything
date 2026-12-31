import AppKit

#if SELF_TEST
Prefs.store = UserDefaults(suiteName: "com.serenbuild.InspireAnything.selftest")!
Prefs.store.removePersistentDomain(forName: "com.serenbuild.InspireAnything.selftest")
SelfTest.main()
#endif
