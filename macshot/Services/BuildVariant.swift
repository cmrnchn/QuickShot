enum BuildVariant {
    #if QUICKSHOT
    static let isOffline = false
    static let displayName = "QuickShot"
    #elseif OFFLINE
    static let isOffline = true
    static let displayName = "macshot Offline"
    #else
    static let isOffline = false
    static let displayName = "macshot"
    #endif
}
