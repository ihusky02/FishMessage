import QtQuick 2.0
import Sailfish.Silica 1.0
import Sailfish.Messages 1.0
import org.nemomobile.commhistory 1.0
import org.nemomobile.messages.internal 1.0
import io.thp.pyotherside 1.5
import "pages"
import "cover"

ApplicationWindow {
    id: appWindow

    property string appVersion: "0.1.1"
    property bool updateAvailable: false
    property string latestVersion: ""
    property string latestTag: ""
    property string latestNotes: ""
    property string latestDownloadUrl: ""
    property string latestSha256Url: ""
    property string latestHtmlUrl: "https://github.com/ihusky02/FishMessage/releases"
    property bool updateChecking: false
    property bool updateInstalling: false
    property string updateStatusText: ""
    property bool updateInstalledNeedsRestart: false

    property int totalUnread: 0
    property bool backendLoaded: false
    property var _pendingBackendCalls: []

    // Prefer auto-updated QML in ~/.local/share/harbour-fishmessage/runtime/qml/ when installed
    property string _userRuntimeQml: "file://" + StandardPaths.genericData + "/harbour-fishmessage/runtime/qml/"
    property bool useUserRuntime: false

    function pageUrl(relPath) {
        return useUserRuntime ? (_userRuntimeQml + relPath) : Qt.resolvedUrl(relPath)
    }

    // Zero-RAM check whether a user runtime override exists on disk
    Loader {
        id: runtimeProbe
        visible: false
        width: 0
        height: 0
        source: appWindow._userRuntimeQml + "RuntimeMarker.qml"
        onStatusChanged: {
            if (status === Loader.Ready) {
                appWindow.useUserRuntime = true
                if (item && item.runtimeVersion) {
                    appWindow.appVersion = item.runtimeVersion
                }
                source = "" // Immediately unload probe to save RAM
            } else if (status === Loader.Error) {
                appWindow.useUserRuntime = false
            }
        }
    }

    initialPage: Component { MainPage {} }
    cover: Component { CoverPage {} }
    allowedOrientations: defaultAllowedOrientations

    // Native C++ Sailfish messaging engine (shared, low-RAM, live-synced with commhistoryd)
    TelepathyChannelManager {
        id: channelManager
        handlerName: "org.sailfishos.FishMessage"
    }

    CommGroupManager {
        id: groupManager
        useBackgroundThread: true
    }

    CommContactGroupModel {
        id: groupModel
        manager: groupManager

        onCountChanged: appWindow.recalcUnread()
        onContactGroupCreated: appWindow.recalcUnread()
        onContactGroupChanged: appWindow.recalcUnread()
        onContactGroupRemoved: appWindow.recalcUnread()
    }

    MmsHelper {
        id: mmsHelper
    }

    function recalcUnread() {
        var sum = 0
        var c = groupModel.count
        for (var i = 0; i < c; i++) {
            var g = groupModel.at(i)
            if (g && g.unreadMessages > 0) {
                sum += g.unreadMessages
            }
        }
        totalUnread = sum
    }

    function defaultLocalUid() {
        if (MessageUtils && MessageUtils.telepathyAccounts && MessageUtils.telepathyAccounts.ringAccountPath) {
            return MessageUtils.telepathyAccounts.ringAccountPath
        }
        return "/org/freedesktop/Telepathy/Account/ring/tel/account0"
    }

    function currentSimImsi() {
        try {
            if (MessageUtils && MessageUtils.simManager && MessageUtils.voiceModemPath) {
                var idx = MessageUtils.simManager.indexOfModem(MessageUtils.voiceModemPath)
                if (idx >= 0) {
                    var info = MessageUtils.simManager.modemSimModel.get(idx)
                    if (info && info.imsi) return info.imsi
                }
            }
        } catch (e) {}
        return ""
    }

    function sendSms(localUid, remoteUid, text) {
        var trimmed = (text || "").trim()
        var target = (remoteUid || "").trim()
        if (trimmed.length === 0 || target.length === 0) return false
        var luid = (localUid && localUid.length > 0) ? localUid : defaultLocalUid()
        try {
            var ch = channelManager.getConversation(luid, target)
            if (ch) {
                ch.sendMessage(trimmed)
                return true
            }
        } catch (e) {
            console.warn("FishMessage sendSms error:", e)
        }
        return false
    }

    function sendMms(remoteUids, filePath, text) {
        var recipients = Array.isArray(remoteUids) ? remoteUids : [String(remoteUids || "").trim()]
        recipients = recipients.filter(function(r) { return r && r.length > 0 })
        if (recipients.length === 0) return false

        var parts = []
        var cleanPath = String(filePath || "")
        if (cleanPath.indexOf("file://") === 0) cleanPath = cleanPath.slice(7)
        if (cleanPath.length > 0) {
            parts.push({ "contentId": "1", "path": cleanPath })
        }
        var trimmed = (text || "").trim()
        if (trimmed.length > 0) {
            parts.push({ "contentId": "2", "contentType": "text/plain", "freeText": trimmed })
        }
        if (parts.length === 0) return false

        var imsi = currentSimImsi()
        try {
            if (imsi.length > 0) {
                mmsHelper.sendMessage(imsi, recipients, [], [], "", parts)
            } else {
                mmsHelper.sendMessage(recipients, [], [], "", parts)
            }
            return true
        } catch (e) {
            console.warn("FishMessage sendMms error:", e)
            return false
        }
    }

    // Lazy Python helper: stays unloaded (0 KB Python RAM) until archive/attachment/update is actually used
    Python {
        id: py
        property bool initialized: false

        function ensureLoaded(callback) {
            if (appWindow.backendLoaded) {
                if (callback) callback()
                return
            }
            if (callback) appWindow._pendingBackendCalls.push(callback)
            if (initialized) return
            initialized = true

            var userPy = StandardPaths.genericData + "/harbour-fishmessage/runtime/python"
            addImportPath(userPy)
            var relUrl = Qt.resolvedUrl("../python").toString()
            var relPath = relUrl.indexOf("file://") === 0 ? relUrl.slice(7) : relUrl
            addImportPath(relPath)
            addImportPath("/usr/share/harbour-fishmessage/python")

            setHandler("updateCheckFinished", function(res) {
                appWindow.updateChecking = false
                if (!res) return
                if (res.currentVersion) appWindow.appVersion = res.currentVersion
                appWindow.updateAvailable = !!res.hasUpdate
                appWindow.latestVersion = res.latestVersion || appWindow.appVersion
                appWindow.latestTag = res.tag || ""
                appWindow.latestNotes = res.notes || ""
                appWindow.latestDownloadUrl = res.downloadUrl || ""
                appWindow.latestSha256Url = res.sha256Url || ""
                if (res.htmlUrl) appWindow.latestHtmlUrl = res.htmlUrl
                if (!res.ok) {
                    appWindow.updateStatusText = "Update check failed: " + (res.error || "network error")
                } else if (res.hasUpdate) {
                    appWindow.updateStatusText = "New version available: v" + res.latestVersion
                } else {
                    appWindow.updateStatusText = "FishMessage is up to date (v" + appWindow.appVersion + ")"
                }
            })

            setHandler("updateInstallProgress", function(p) {
                if (p && p.stage) appWindow.updateStatusText = p.stage
            })

            setHandler("updateInstallFinished", function(res) {
                appWindow.updateInstalling = false
                if (res && res.ok) {
                    appWindow.appVersion = res.installedVersion || appWindow.latestVersion
                    appWindow.updateAvailable = false
                    appWindow.updateInstalledNeedsRestart = true
                    appWindow.updateStatusText = "Updated to v" + appWindow.appVersion + "! Close and reopen FishMessage."
                } else {
                    appWindow.updateStatusText = "Update failed: " + ((res && res.error) ? res.error : "unknown error")
                }
            })

            importModule("fishmessage_backend", function() {
                appWindow.backendLoaded = true
                call("fishmessage_backend.get_current_version", [], function(v) {
                    if (v) appWindow.appVersion = v
                })
                var queue = appWindow._pendingBackendCalls.slice()
                appWindow._pendingBackendCalls = []
                for (var i = 0; i < queue.length; i++) {
                    queue[i]()
                }
            })
        }

        onError: {
            appWindow.updateChecking = false
            appWindow.updateInstalling = false
            appWindow.updateStatusText = "Helper error: " + traceback
        }
    }

    function callBackend(fn, args, cb) {
        py.ensureLoaded(function() {
            py.call("fishmessage_backend." + fn, args || [], cb || function() {})
        })
    }

    function checkForUpdates(force) {
        if (updateChecking || updateInstalling) return
        if (force) {
            updateChecking = true
            updateStatusText = "Checking GitHub for updates..."
        }
        callBackend("check_update", [!!force])
    }

    function installLatestUpdate() {
        if (updateInstalling || !latestDownloadUrl) return
        updateInstalling = true
        updateStatusText = "Starting download..."
        callBackend("install_update", [latestDownloadUrl, latestSha256Url, latestVersion])
    }

    function openConversation(contactGroup, title, localUid, remoteUid) {
        pageStack.push(pageUrl("pages/ConversationPage.qml"), {
            "contactGroup": contactGroup,
            "conversationTitle": title,
            "localUid": localUid,
            "remoteUid": remoteUid
        })
    }

    function formatShortTime(dt) {
        if (!dt) return ""
        try {
            var now = new Date()
            if (dt.toDateString() === now.toDateString()) {
                return Qt.formatTime(dt, "hh:mm")
            }
            return Qt.formatDate(dt, "dd.MM.yyyy")
        } catch (e) {
            return ""
        }
    }

    function formatFullTime(dt) {
        if (!dt) return ""
        try {
            return Qt.formatDateTime(dt, "yyyy-MM-dd hh:mm")
        } catch (e) {
            return ""
        }
    }

    // Gentle once-per-day update check 6 seconds after launch (skipped if checked within 24h)
    Timer {
        interval: 6000
        running: true
        repeat: false
        onTriggered: appWindow.checkForUpdates(false)
    }
}
