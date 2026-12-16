import QtQuick 2.0
import Sailfish.Silica 1.0
import Sailfish.Pickers 1.0
import org.nemomobile.commhistory 1.0

Page {
    id: convPage

    property var contactGroup: null
    property string conversationTitle: ""
    property string localUid: ""
    property string remoteUid: ""

    property int messageLimit: 50
    property bool selectionMode: false
    property var selectedMap: ({})   // eventId -> serialized msg snapshot
    property int selectedCount: 0
    property string statusBanner: ""

    // Pending MMS attachment chosen via the paperclip button
    property string attachedPath: ""
    property string attachedName: ""
    property string attachedSizeText: ""
    property bool attachedIsImage: false
    property bool attachedTooLarge: false
    property bool showAttachChoices: false
    property bool showArchiveChoices: false

    CommConversationModel {
        id: convModel
        useBackgroundThread: true
        contactGroup: convPage.contactGroup
        limit: convPage.messageLimit
    }

    Component.onCompleted: {
        if (contactGroup) {
            try { contactGroup.markAsRead() } catch (e) {}
        }
    }

    Component.onDestruction: {
        // Release JS selection snapshots & hint QML GC to keep RAM tight
        selectedMap = ({})
        selectedCount = 0
        gc()
    }

    Timer {
        id: bannerTimer
        interval: 3500
        onTriggered: convPage.statusBanner = ""
    }

    function showToast(msg) {
        statusBanner = msg
        bannerTimer.restart()
    }

    function _extractAttachments(parts) {
        var out = []
        if (!parts || !parts.length) return out
        for (var i = 0; i < parts.length; i++) {
            var p = parts[i]
            if (!p) continue
            var ct = String(p.contentType || "")
            var pth = String(p.path || "")
            if (pth.length > 0 && ct.indexOf("smil") < 0 && ct.indexOf("text/plain") !== 0) {
                out.push({ "path": pth, "contentType": ct })
            }
        }
        return out
    }

    function toggleSelectEvent(evId, direction, startTime, freeText, subject, remote, parts) {
        var key = String(evId)
        var m = Object.assign({}, selectedMap)
        if (m[key]) {
            delete m[key]
        } else {
            m[key] = {
                "eventId": evId,
                "direction": (direction === CommHistory.Outbound) ? "sent" : "received",
                "startTime": appWindow.formatFullTime(startTime),
                "freeText": String(freeText || ""),
                "subject": String(subject || ""),
                "remoteUid": String(remote || convPage.remoteUid || ""),
                "attachments": _extractAttachments(parts)
            }
        }
        selectedMap = m
        selectedCount = Object.keys(m).length
        if (selectedCount === 0) {
            selectionMode = false
            showArchiveChoices = false
        }
    }

    function selectAllLoaded() {
        var total = convModel.rowCount()
        if (total <= 0) return
        if (selectedCount >= total) {
            selectedMap = ({})
            selectedCount = 0
            return
        }
        // Gather via visible/loaded indices from model
        var m = {}
        for (var i = 0; i < total; i++) {
            var ev = convModel.event(i)
            if (!ev) continue
            var key = String(ev.id)
            m[key] = {
                "eventId": ev.id,
                "direction": (ev.direction === CommHistory.Outbound) ? "sent" : "received",
                "startTime": appWindow.formatFullTime(ev.startTime),
                "freeText": String(ev.freeText || ""),
                "subject": String(ev.subject || ""),
                "remoteUid": String(ev.remoteUid || convPage.remoteUid || ""),
                "attachments": _extractAttachments(ev.messageParts)
            }
        }
        selectedMap = m
        selectedCount = Object.keys(m).length
    }

    function exitSelection() {
        selectionMode = false
        showArchiveChoices = false
        selectedMap = ({})
        selectedCount = 0
    }

    function deleteSelectedMessages() {
        var keys = Object.keys(selectedMap)
        if (keys.length === 0) return
        var ids = keys.map(function(k) { return parseInt(k, 10) })
        exitSelection()
        remorse.execute("Deleting " + ids.length + " message(s)", function() {
            for (var i = 0; i < ids.length; i++) {
                try {
                    convModel.deleteEvent(ids[i])
                } catch (e) {
                    console.warn("deleteEvent failed:", ids[i], e)
                }
            }
            showToast("Deleted " + ids.length + " message(s)")
        })
    }

    function archiveSelectedMessages(deleteAfter) {
        var keys = Object.keys(selectedMap)
        if (keys.length === 0) return
        var items = []
        var ids = []
        for (var i = 0; i < keys.length; i++) {
            var obj = selectedMap[keys[i]]
            items.push(obj)
            ids.push(parseInt(keys[i], 10))
        }
        exitSelection()
        appWindow.callBackend("archive_messages", [conversationTitle, remoteUid, items], function(res) {
            if (res && res.ok) {
                if (deleteAfter) {
                    for (var j = 0; j < ids.length; j++) {
                        try { convModel.deleteEvent(ids[j]) } catch (e) {}
                    }
                    showToast("Archived & removed " + res.count + " message(s)")
                } else {
                    showToast("Archived " + res.count + " message(s)")
                }
            } else {
                showToast("Archive failed")
            }
        })
    }

    function clearAttachment() {
        attachedPath = ""
        attachedName = ""
        attachedSizeText = ""
        attachedIsImage = false
        attachedTooLarge = false
    }

    function setAttachmentFromUrl(urlStr) {
        showAttachChoices = false
        if (!urlStr || String(urlStr).length === 0) return
        appWindow.callBackend("inspect_attachment", [String(urlStr)], function(info) {
            if (info && info.ok) {
                attachedPath = info.path
                attachedName = info.name
                attachedSizeText = info.sizeText
                attachedIsImage = !!info.isImage
                attachedTooLarge = !!info.tooLargeWarning
            } else {
                showToast("Could not attach file")
            }
        })
    }

    function openImagePicker() {
        showAttachChoices = false
        var picker = pageStack.push("Sailfish.Pickers.ImagePickerPage", {
            "title": "Select photo for MMS"
        })
        picker.selectedContentPropertiesChanged.connect(function() {
            if (picker.selectedContentProperties && picker.selectedContentProperties.filePath) {
                convPage.setAttachmentFromUrl(picker.selectedContentProperties.filePath)
            } else if (picker.selectedContent) {
                convPage.setAttachmentFromUrl(picker.selectedContent)
            }
        })
    }

    function openFilePicker() {
        showAttachChoices = false
        var picker = pageStack.push("Sailfish.Pickers.FilePickerPage", {
            "title": "Select file for MMS"
        })
        picker.selectedContentPropertiesChanged.connect(function() {
            if (picker.selectedContentProperties && picker.selectedContentProperties.filePath) {
                convPage.setAttachmentFromUrl(picker.selectedContentProperties.filePath)
            } else if (picker.selectedContent) {
                convPage.setAttachmentFromUrl(picker.selectedContent)
            }
        })
    }

    function sendCurrentMessage() {
        var txt = messageInput.text
        var hasAtt = attachedPath.length > 0
        var hasTxt = txt.trim().length > 0
        if (!hasAtt && !hasTxt) return

        var ok = false
        if (hasAtt) {
            ok = appWindow.sendMms([remoteUid], attachedPath, txt)
            if (ok) {
                clearAttachment()
                messageInput.text = ""
                showToast("Sending MMS...")
            } else {
                showToast("MMS send failed")
            }
        } else {
            ok = appWindow.sendSms(localUid, remoteUid, txt)
            if (ok) {
                messageInput.text = ""
            } else {
                showToast("SMS send failed")
            }
        }
    }

    RemorsePopup {
        id: remorse
    }

    // Header
    PageHeader {
        id: pageHdr
        title: convPage.selectionMode
               ? ("Selected: " + convPage.selectedCount)
               : (convPage.conversationTitle || convPage.remoteUid || "Conversation")
        description: convPage.statusBanner.length > 0
                     ? convPage.statusBanner
                     : (convPage.conversationTitle !== convPage.remoteUid ? convPage.remoteUid : "")
    }

    // Message list (newest at bottom, lazy-loaded via CommConversationModel.limit)
    SilicaListView {
        id: msgList
        anchors {
            top: pageHdr.bottom
            left: parent.left
            right: parent.right
            bottom: bottomArea.top
        }
        clip: true
        cacheBuffer: 320
        verticalLayoutDirection: ListView.BottomToTop
        model: convModel
        spacing: Theme.paddingSmall

        PullDownMenu {
            MenuItem {
                text: convPage.selectionMode ? "Cancel selection" : "Select messages"
                onClicked: {
                    if (convPage.selectionMode) convPage.exitSelection()
                    else convPage.selectionMode = true
                }
            }
            MenuItem {
                visible: convModel.rowCount() >= convPage.messageLimit
                text: "Load older messages (+50)"
                onClicked: convPage.messageLimit += 50
            }
            MenuItem {
                text: "Archived messages"
                onClicked: pageStack.push(appWindow.pageUrl("pages/ArchivePage.qml"))
            }
        }

        delegate: Item {
            id: bubbleWrap
            width: msgList.width
            height: bubbleCol.height + Theme.paddingSmall

            property bool isOutbound: model.direction === CommHistory.Outbound
            property bool isSelected: !!convPage.selectedMap[String(model.eventId)]
            property var partsList: model.messageParts ? model.messageParts : []

            BackgroundItem {
                anchors.fill: parent
                highlighted: down || bubbleWrap.isSelected

                onClicked: {
                    if (convPage.selectionMode) {
                        convPage.toggleSelectEvent(
                            model.eventId,
                            model.direction,
                            model.startTime,
                            model.freeText,
                            model.subject,
                            model.remoteUid,
                            bubbleWrap.partsList
                        )
                    }
                }

                onPressAndHold: {
                    if (!convPage.selectionMode) convPage.selectionMode = true
                    convPage.toggleSelectEvent(
                        model.eventId,
                        model.direction,
                        model.startTime,
                        model.freeText,
                        model.subject,
                        model.remoteUid,
                        bubbleWrap.partsList
                    )
                }

                Row {
                    id: bubbleCol
                    anchors {
                        left: parent.left
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                        leftMargin: Theme.horizontalPageMargin
                        rightMargin: Theme.horizontalPageMargin
                    }
                    layoutDirection: bubbleWrap.isOutbound ? Qt.RightToLeft : Qt.LeftToRight
                    spacing: Theme.paddingSmall

                    // Selection checkmark circle
                    Rectangle {
                        visible: convPage.selectionMode
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.iconSizeSmall
                        height: Theme.iconSizeSmall
                        radius: width / 2
                        color: bubbleWrap.isSelected ? Theme.highlightColor : "transparent"
                        border.color: bubbleWrap.isSelected ? Theme.highlightColor : Theme.secondaryColor
                        border.width: 2

                        Label {
                            anchors.centerIn: parent
                            visible: bubbleWrap.isSelected
                            text: "✓"
                            font.pixelSize: Theme.fontSizeExtraSmall
                            font.bold: true
                            color: Theme.darkPrimaryColor
                        }
                    }

                    // Message bubble
                    Rectangle {
                        id: bubbleRect
                        width: Math.min(parent.width * (convPage.selectionMode ? 0.78 : 0.84), Math.max(Theme.itemSizeExtraLarge * 1.4, innerCol.implicitWidth + Theme.paddingLarge * 1.4))
                        height: innerCol.height + Theme.paddingMedium * 1.6
                        radius: Theme.paddingMedium
                        color: bubbleWrap.isSelected
                               ? Theme.rgba(Theme.highlightBackgroundColor, 0.42)
                               : (bubbleWrap.isOutbound
                                  ? Theme.rgba(Theme.highlightBackgroundColor, 0.24)
                                  : Theme.rgba(Theme.secondaryHighlightColor, 0.12))
                        border.width: bubbleWrap.isSelected ? 2 : 0
                        border.color: Theme.highlightColor

                        Column {
                            id: innerCol
                            anchors {
                                left: parent.left
                                right: parent.right
                                verticalCenter: parent.verticalCenter
                                leftMargin: Theme.paddingMedium
                                rightMargin: Theme.paddingMedium
                            }
                            spacing: Theme.paddingSmall / 2

                            Label {
                                visible: model.subject && model.subject.length > 0
                                width: parent.width
                                text: model.subject || ""
                                font.pixelSize: Theme.fontSizeSmall
                                font.bold: true
                                color: Theme.highlightColor
                                wrapMode: Text.Wrap
                            }

                            // MMS Attachments (RAM-capped thumbnails!)
                            Repeater {
                                model: bubbleWrap.partsList
                                delegate: Item {
                                    property string ct: modelData && modelData.contentType ? String(modelData.contentType) : ""
                                    property string pth: modelData && modelData.path ? String(modelData.path) : ""
                                    property bool showPart: pth.length > 0 && ct.indexOf("smil") < 0 && ct.indexOf("text/plain") !== 0
                                    property bool isImg: ct.indexOf("image/") === 0

                                    visible: showPart
                                    width: innerCol.width
                                    height: showPart ? (isImg ? imgThumb.height + Theme.paddingSmall : fileLbl.height + Theme.paddingSmall) : 0

                                    Image {
                                        id: imgThumb
                                        visible: isImg && showPart
                                        width: Math.min(parent.width, Theme.itemSizeHuge * 2.2)
                                        height: visible ? Math.min(Theme.itemSizeHuge * 2.2, width * 0.75) : 0
                                        source: isImg ? ("file://" + pth) : ""
                                        fillMode: Image.PreserveAspectCrop
                                        clip: true
                                        asynchronous: true
                                        cache: false
                                        sourceSize.width: 360
                                        sourceSize.height: 360
                                    }

                                    Label {
                                        id: fileLbl
                                        visible: !isImg && showPart
                                        width: parent.width
                                        text: "📎 " + pth.split("/").pop()
                                        font.pixelSize: Theme.fontSizeSmall
                                        color: Theme.highlightColor
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }

                            Label {
                                visible: model.freeText && model.freeText.length > 0
                                width: parent.width
                                text: model.freeText || ""
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.primaryColor
                                wrapMode: Text.Wrap
                            }

                            Label {
                                width: parent.width
                                horizontalAlignment: Text.AlignRight
                                text: appWindow.formatFullTime(model.startTime)
                                      + (model.eventType === CommHistory.MMSEvent ? " • MMS" : "")
                                font.pixelSize: Theme.fontSizeTiny
                                color: Theme.secondaryColor
                            }
                        }
                    }
                }
            }
        }

        VerticalScrollDecorator {}
    }

    // Bottom Dock: EITHER Multi-Select Action Bar OR Composer with Paperclip (📎)
    Column {
        id: bottomArea
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }

        // Archive choice strip (Archive copy vs Archive & Delete)
        Rectangle {
            visible: convPage.selectionMode && convPage.showArchiveChoices
            width: parent.width
            height: archiveChoiceRow.height + Theme.paddingMedium
            color: Theme.rgba(Theme.highlightDimmerColor, 0.96)

            Row {
                id: archiveChoiceRow
                anchors.centerIn: parent
                spacing: Theme.paddingMedium

                Button {
                    text: "Archive copy"
                    preferredWidth: Theme.buttonWidthSmall
                    onClicked: convPage.archiveSelectedMessages(false)
                }

                Button {
                    text: "Archive & delete"
                    preferredWidth: Theme.buttonWidthSmall
                    onClicked: convPage.archiveSelectedMessages(true)
                }
            }
        }

        // Multi-Select Action Bar
        Rectangle {
            visible: convPage.selectionMode
            width: parent.width
            height: Theme.itemSizeMedium
            color: Theme.rgba(Theme.highlightDimmerColor, 0.94)

            Row {
                anchors.centerIn: parent
                spacing: Theme.paddingLarge * 1.4

                IconButton {
                    icon.source: "image://theme/icon-m-acknowledge"
                    onClicked: convPage.selectAllLoaded()
                }

                IconButton {
                    enabled: convPage.selectedCount > 0
                    icon.source: "image://theme/icon-m-backup"
                    onClicked: convPage.showArchiveChoices = !convPage.showArchiveChoices
                }

                IconButton {
                    enabled: convPage.selectedCount > 0
                    icon.source: "image://theme/icon-m-delete"
                    onClicked: convPage.deleteSelectedMessages()
                }

                IconButton {
                    icon.source: "image://theme/icon-m-close"
                    onClicked: convPage.exitSelection()
                }
            }
        }

        // Paperclip attachment type chooser (Photo vs File)
        Rectangle {
            visible: !convPage.selectionMode && convPage.showAttachChoices
            width: parent.width
            height: attachChoiceRow.height + Theme.paddingMedium
            color: Theme.rgba(Theme.highlightDimmerColor, 0.96)

            Row {
                id: attachChoiceRow
                anchors.centerIn: parent
                spacing: Theme.paddingMedium

                Button {
                    text: "Photo / Image"
                    preferredWidth: Theme.buttonWidthSmall
                    onClicked: convPage.openImagePicker()
                }

                Button {
                    text: "Any File"
                    preferredWidth: Theme.buttonWidthSmall
                    onClicked: convPage.openFilePicker()
                }
            }
        }

        // Selected MMS Attachment preview strip
        Rectangle {
            visible: !convPage.selectionMode && convPage.attachedPath.length > 0
            width: parent.width
            height: Theme.itemSizeSmall + Theme.paddingSmall
            color: Theme.rgba(Theme.highlightBackgroundColor, 0.18)

            Row {
                anchors {
                    fill: parent
                    leftMargin: Theme.horizontalPageMargin
                    rightMargin: Theme.paddingSmall
                }
                spacing: Theme.paddingMedium

                Image {
                    visible: convPage.attachedIsImage
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.iconSizeMedium
                    height: Theme.iconSizeMedium
                    source: convPage.attachedIsImage ? ("file://" + convPage.attachedPath) : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    sourceSize.width: 88
                    sourceSize.height: 88
                }

                Image {
                    visible: !convPage.attachedIsImage
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.iconSizeMedium
                    height: Theme.iconSizeMedium
                    source: "image://theme/icon-m-file-document"
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - Theme.iconSizeMedium - removeAttBtn.width - Theme.paddingMedium * 2

                    Label {
                        width: parent.width
                        text: convPage.attachedName
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.primaryColor
                        truncationMode: TruncationMode.Fade
                    }

                    Label {
                        width: parent.width
                        text: "MMS • " + convPage.attachedSizeText
                              + (convPage.attachedTooLarge ? " (large for MMS)" : "")
                        font.pixelSize: Theme.fontSizeExtraSmall
                        color: convPage.attachedTooLarge ? Theme.errorColor : Theme.highlightColor
                    }
                }

                IconButton {
                    id: removeAttBtn
                    anchors.verticalCenter: parent.verticalCenter
                    icon.source: "image://theme/icon-m-clear"
                    onClicked: convPage.clearAttachment()
                }
            }
        }

        // Message Composer Bar with Paperclip (📎) directly inside the text input row!
        Rectangle {
            visible: !convPage.selectionMode
            width: parent.width
            height: Math.max(Theme.itemSizeMedium, messageInput.height + Theme.paddingSmall)
            color: Theme.rgba(Theme.overlayBackgroundColor, 0.25)

            Row {
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: Theme.paddingSmall
                    rightMargin: Theme.paddingSmall
                }
                spacing: 0

                // Paperclip button (MMS file/image selector) right in the text input area
                IconButton {
                    id: attachBtn
                    anchors.verticalCenter: parent.verticalCenter
                    icon.source: "image://theme/icon-m-attach"
                    highlighted: down || convPage.showAttachChoices || convPage.attachedPath.length > 0
                    onClicked: convPage.showAttachChoices = !convPage.showAttachChoices
                }

                TextArea {
                    id: messageInput
                    width: parent.width - attachBtn.width - sendBtn.width
                    placeholderText: convPage.attachedPath.length > 0 ? "Add MMS caption..." : "Write SMS or attach MMS..."
                    labelVisible: false
                    height: Math.min(Theme.itemSizeLarge * 2.2, Math.max(Theme.itemSizeSmall, implicitHeight))
                }

                IconButton {
                    id: sendBtn
                    anchors.verticalCenter: parent.verticalCenter
                    enabled: messageInput.text.trim().length > 0 || convPage.attachedPath.length > 0
                    icon.source: "image://theme/icon-m-send"
                    onClicked: convPage.sendCurrentMessage()
                }
            }
        }
    }
}
