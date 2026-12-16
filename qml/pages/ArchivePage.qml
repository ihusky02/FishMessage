import QtQuick 2.0
import Sailfish.Silica 1.0

Page {
    id: archivePage

    property var archives: []
    property string viewingId: ""
    property string viewingTitle: ""
    property var viewingMessages: []
    property int viewingOffset: 0
    property bool viewingHasMore: false

    function loadList() {
        viewingId = ""
        viewingMessages = []
        appWindow.callBackend("list_archives", [], function(res) {
            archivePage.archives = res || []
        })
    }

    function openArchive(arch) {
        viewingId = arch.id
        viewingTitle = arch.title || arch.id
        viewingOffset = 0
        viewingMessages = []
        loadMoreMessages()
    }

    function loadMoreMessages() {
        appWindow.callBackend("read_archive", [viewingId, 40, viewingOffset], function(res) {
            if (res && res.ok) {
                viewingMessages = viewingMessages.concat(res.messages || [])
                viewingOffset = viewingMessages.length
                viewingHasMore = !!res.hasMore
            }
        })
    }

    function removeArchive(aid) {
        appWindow.callBackend("delete_archive", [aid], function() {
            loadList()
        })
    }

    Component.onCompleted: loadList()
    Component.onDestruction: {
        archives = []
        viewingMessages = []
        gc()
    }

    SilicaListView {
        id: listView
        anchors.fill: parent
        cacheBuffer: 260
        model: archivePage.viewingId.length > 0 ? archivePage.viewingMessages : archivePage.archives

        PullDownMenu {
            MenuItem {
                visible: archivePage.viewingId.length > 0
                text: "Back to archive list"
                onClicked: archivePage.loadList()
            }
            MenuItem {
                visible: archivePage.viewingId.length > 0 && archivePage.viewingHasMore
                text: "Load next 40 messages"
                onClicked: archivePage.loadMoreMessages()
            }
            MenuItem {
                visible: archivePage.viewingId.length === 0
                text: "Refresh"
                onClicked: archivePage.loadList()
            }
        }

        header: PageHeader {
            title: archivePage.viewingId.length > 0 ? archivePage.viewingTitle : "Archived messages"
            description: archivePage.viewingId.length > 0
                         ? (archivePage.viewingMessages.length + " loaded")
                         : "~/.local/share/harbour-fishmessage/archive/"
        }

        ViewPlaceholder {
            enabled: listView.count === 0
            text: archivePage.viewingId.length > 0 ? "Archive is empty" : "No archived messages yet"
            hintText: archivePage.viewingId.length > 0
                      ? ""
                      : "Long-press messages in any conversation to select & archive"
        }

        delegate: ListItem {
            id: archItem
            width: listView.width
            contentHeight: archivePage.viewingId.length > 0
                           ? (msgCol.height + Theme.paddingMedium)
                           : Theme.itemSizeMedium

            menu: ContextMenu {
                enabled: archivePage.viewingId.length === 0
                MenuItem {
                    text: "Delete archive"
                    onClicked: {
                        var aid = modelData.id
                        archItem.remorseAction("Deleting archive", function() {
                            archivePage.removeArchive(aid)
                        })
                    }
                }
            }

            onClicked: {
                if (archivePage.viewingId.length === 0) {
                    archivePage.openArchive(modelData)
                }
            }

            // Archive batch list item
            Column {
                visible: archivePage.viewingId.length === 0
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: Theme.horizontalPageMargin
                    rightMargin: Theme.horizontalPageMargin
                }

                Label {
                    width: parent.width
                    text: (modelData && modelData.title) ? modelData.title : ""
                    font.pixelSize: Theme.fontSizeMedium
                    color: archItem.highlighted ? Theme.highlightColor : Theme.primaryColor
                    truncationMode: TruncationMode.Fade
                }

                Label {
                    width: parent.width
                    text: modelData
                          ? ((modelData.count || 0) + " messages • " + (modelData.archivedAt || ""))
                          : ""
                    font.pixelSize: Theme.fontSizeExtraSmall
                    color: Theme.secondaryColor
                }
            }

            // Individual archived message item
            Column {
                id: msgCol
                visible: archivePage.viewingId.length > 0
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: Theme.horizontalPageMargin
                    rightMargin: Theme.horizontalPageMargin
                }
                spacing: 4

                Label {
                    width: parent.width
                    text: modelData
                          ? ((modelData.direction === "sent" ? "You" : (modelData.remoteUid || "Contact")) + " • " + (modelData.startTime || ""))
                          : ""
                    font.pixelSize: Theme.fontSizeExtraSmall
                    color: (modelData && modelData.direction === "sent") ? Theme.highlightColor : Theme.secondaryHighlightColor
                }

                Label {
                    width: parent.width
                    text: (modelData && modelData.freeText) ? modelData.freeText : "[MMS attachment]"
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.primaryColor
                    wrapMode: Text.Wrap
                }
            }
        }

        VerticalScrollDecorator {}
    }
}
