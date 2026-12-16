import QtQuick 2.0
import Sailfish.Silica 1.0
import Sailfish.Pickers 1.0
import org.nemomobile.contacts 1.0

Page {
    id: newMsgPage

    property string attachedPath: ""
    property string attachedName: ""
    property string attachedSizeText: ""
    property bool attachedIsImage: false
    property bool showAttachChoices: false
    property string errorText: ""

    PeopleModel {
        id: contactsModel
        requiredProperty: PeopleModel.PhoneNumberRequired
        filterPattern: recipientField.text
    }

    function clearAttachment() {
        attachedPath = ""
        attachedName = ""
        attachedSizeText = ""
        attachedIsImage = false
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
            } else {
                errorText = (info && info.error) ? info.error : "Could not attach file (max 10 MB)"
            }
        })
    }

    function openImagePicker() {
        showAttachChoices = false
        var picker = pageStack.push("Sailfish.Pickers.ImagePickerPage", { "title": "Select photo for MMS" })
        picker.selectedContentPropertiesChanged.connect(function() {
            if (picker.selectedContentProperties && picker.selectedContentProperties.filePath) {
                newMsgPage.setAttachmentFromUrl(picker.selectedContentProperties.filePath)
            } else if (picker.selectedContent) {
                newMsgPage.setAttachmentFromUrl(picker.selectedContent)
            }
        })
    }

    function openFilePicker() {
        showAttachChoices = false
        var picker = pageStack.push("Sailfish.Pickers.FilePickerPage", { "title": "Select file for MMS" })
        picker.selectedContentPropertiesChanged.connect(function() {
            if (picker.selectedContentProperties && picker.selectedContentProperties.filePath) {
                newMsgPage.setAttachmentFromUrl(picker.selectedContentProperties.filePath)
            } else if (picker.selectedContent) {
                newMsgPage.setAttachmentFromUrl(picker.selectedContent)
            }
        })
    }

    function sendMessage() {
        var recipient = recipientField.text.trim()
        var txt = bodyInput.text
        var hasAtt = attachedPath.length > 0
        if (recipient.length === 0) {
            errorText = "Enter a phone number or select a contact"
            return
        }
        if (!hasAtt && txt.trim().length === 0) {
            errorText = "Enter a message or attach a file"
            return
        }
        errorText = ""
        var ok = hasAtt
                 ? appWindow.sendMms([recipient], attachedPath, txt)
                 : appWindow.sendSms(appWindow.defaultLocalUid(), recipient, txt)
        if (ok) {
            pageStack.pop()
        } else {
            errorText = hasAtt ? "Failed to send MMS" : "Failed to send SMS"
        }
    }

    PageHeader {
        id: hdr
        title: "New message"
    }

    Column {
        id: topArea
        anchors {
            top: hdr.bottom
            left: parent.left
            right: parent.right
        }

        TextField {
            id: recipientField
            width: parent.width
            label: "Recipient (phone number or search contact)"
            placeholderText: "+48... or contact name"
            EnterKey.iconSource: "image://theme/icon-m-enter-next"
            EnterKey.onClicked: bodyInput.forceActiveFocus()
        }

        Label {
            visible: newMsgPage.errorText.length > 0
            x: Theme.horizontalPageMargin
            width: parent.width - Theme.horizontalPageMargin * 2
            text: newMsgPage.errorText
            font.pixelSize: Theme.fontSizeExtraSmall
            color: Theme.errorColor
            wrapMode: Text.Wrap
        }
    }

    // Lightweight contact suggestions when typing a name or partial number
    SilicaListView {
        id: contactList
        anchors {
            top: topArea.bottom
            left: parent.left
            right: parent.right
            bottom: composerDock.top
        }
        clip: true
        cacheBuffer: 200
        model: recipientField.text.trim().length > 0 ? contactsModel : null

        delegate: BackgroundItem {
            width: contactList.width
            height: Theme.itemSizeSmall
            property string phoneNum: (model.person && model.person.phoneDetails && model.person.phoneDetails.length > 0)
                                      ? model.person.phoneDetails[0].number
                                      : ""
            visible: phoneNum.length > 0
            onClicked: {
                recipientField.text = phoneNum
                bodyInput.forceActiveFocus()
            }

            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: Theme.horizontalPageMargin
                    rightMargin: Theme.horizontalPageMargin
                }

                Label {
                    width: parent.width
                    text: model.displayLabel || phoneNum
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.primaryColor
                    truncationMode: TruncationMode.Fade
                }
                Label {
                    width: parent.width
                    text: phoneNum
                    font.pixelSize: Theme.fontSizeExtraSmall
                    color: Theme.secondaryColor
                }
            }
        }
    }

    // Composer Dock with Paperclip (📎)
    Column {
        id: composerDock
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }

        Rectangle {
            visible: newMsgPage.showAttachChoices
            width: parent.width
            height: attachRow.height + Theme.paddingMedium
            color: Theme.rgba(Theme.highlightDimmerColor, 0.96)

            Row {
                id: attachRow
                anchors.centerIn: parent
                spacing: Theme.paddingMedium

                Button {
                    text: "Photo / Image"
                    preferredWidth: Theme.buttonWidthSmall
                    onClicked: newMsgPage.openImagePicker()
                }
                Button {
                    text: "Any File"
                    preferredWidth: Theme.buttonWidthSmall
                    onClicked: newMsgPage.openFilePicker()
                }
            }
        }

        Rectangle {
            visible: newMsgPage.attachedPath.length > 0
            width: parent.width
            height: Theme.itemSizeSmall
            color: Theme.rgba(Theme.highlightBackgroundColor, 0.18)

            Row {
                anchors {
                    fill: parent
                    leftMargin: Theme.horizontalPageMargin
                    rightMargin: Theme.paddingSmall
                }
                spacing: Theme.paddingMedium

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - clearBtn.width - Theme.paddingMedium
                    text: "📎 " + newMsgPage.attachedName + " (" + newMsgPage.attachedSizeText + ")"
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.highlightColor
                    truncationMode: TruncationMode.Fade
                }

                IconButton {
                    id: clearBtn
                    anchors.verticalCenter: parent.verticalCenter
                    icon.source: "image://theme/icon-m-clear"
                    onClicked: newMsgPage.clearAttachment()
                }
            }
        }

        Rectangle {
            width: parent.width
            height: Math.max(Theme.itemSizeMedium, bodyInput.height + Theme.paddingSmall)
            color: Theme.rgba(Theme.overlayBackgroundColor, 0.25)

            Row {
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: Theme.paddingSmall
                    rightMargin: Theme.paddingSmall
                }

                IconButton {
                    id: paperclipBtn
                    anchors.verticalCenter: parent.verticalCenter
                    icon.source: "image://theme/icon-m-attach"
                    highlighted: down || newMsgPage.showAttachChoices || newMsgPage.attachedPath.length > 0
                    onClicked: newMsgPage.showAttachChoices = !newMsgPage.showAttachChoices
                }

                TextArea {
                    id: bodyInput
                    width: parent.width - paperclipBtn.width - sendNewBtn.width
                    placeholderText: newMsgPage.attachedPath.length > 0 ? "Add MMS caption..." : "Write SMS or attach MMS..."
                    labelVisible: false
                    height: Math.min(Theme.itemSizeLarge * 2.2, Math.max(Theme.itemSizeSmall, implicitHeight))
                }

                IconButton {
                    id: sendNewBtn
                    anchors.verticalCenter: parent.verticalCenter
                    enabled: recipientField.text.trim().length > 0 && (bodyInput.text.trim().length > 0 || newMsgPage.attachedPath.length > 0)
                    icon.source: "image://theme/icon-m-send"
                    onClicked: newMsgPage.sendMessage()
                }
            }
        }
    }
}
