import QtQuick 2.0
import Sailfish.Silica 1.0

Page {
    id: updatePage

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: col.height + Theme.paddingLarge

        VerticalScrollDecorator {}

        Column {
            id: col
            width: parent.width
            spacing: Theme.paddingMedium

            PageHeader {
                title: "Updates & About"
            }

            SectionHeader {
                text: "FishMessage"
            }

            DetailItem {
                label: "Installed version"
                value: "v" + appWindow.appVersion
            }

            DetailItem {
                label: "GitHub repository"
                value: "ihusky02/FishMessage"
            }

            DetailItem {
                label: "License"
                value: "GPL-3.0-or-later"
            }

            SectionHeader {
                text: "GitHub Auto-Update"
            }

            Row {
                x: Theme.horizontalPageMargin
                width: parent.width - Theme.horizontalPageMargin * 2
                spacing: Theme.paddingMedium

                BusyIndicator {
                    size: BusyIndicatorSize.ExtraSmall
                    running: appWindow.updateChecking || appWindow.updateInstalling
                    visible: running
                    anchors.verticalCenter: parent.verticalCenter
                }

                Label {
                    width: parent.width - ((appWindow.updateChecking || appWindow.updateInstalling) ? Theme.iconSizeExtraSmall + Theme.paddingMedium : 0)
                    wrapMode: Text.Wrap
                    font.pixelSize: Theme.fontSizeSmall
                    color: appWindow.updateAvailable || appWindow.updateInstalledNeedsRestart
                           ? Theme.highlightColor
                           : Theme.secondaryColor
                    text: appWindow.updateStatusText.length > 0
                          ? appWindow.updateStatusText
                          : "Tap below to check GitHub Releases for a newer FishMessage tag."
                }
            }

            Label {
                visible: appWindow.latestNotes.length > 0
                x: Theme.horizontalPageMargin
                width: parent.width - Theme.horizontalPageMargin * 2
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeExtraSmall
                color: Theme.secondaryColor
                text: appWindow.latestNotes
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                enabled: !appWindow.updateChecking && !appWindow.updateInstalling
                text: "Check for updates"
                onClicked: appWindow.checkForUpdates(true)
            }

            Button {
                visible: appWindow.updateAvailable && appWindow.latestDownloadUrl.length > 0
                anchors.horizontalCenter: parent.horizontalCenter
                enabled: !appWindow.updateInstalling
                text: "Download & install v" + appWindow.latestVersion
                onClicked: appWindow.installLatestUpdate()
            }

            SectionHeader {
                text: "Memory & Privacy"
            }

            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - Theme.horizontalPageMargin * 2
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeExtraSmall
                color: Theme.secondaryColor
                text: "FishMessage reads SMS/MMS directly through Sailfish OS's native C++ commhistory models with lazy pagination, RAM-capped MMS thumbnails, and on-demand Python helpers. Archives stay strictly local on your device under ~/.local/share/harbour-fishmessage/archive/."
            }
        }
    }
}
