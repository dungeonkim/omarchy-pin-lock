import QtQuick
import QtQuick.Effects
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PinModel.js" as PinModel

Item {
  id: root

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  property string backgroundPath: ""
  property string videoPosterPath: ""
  property int backgroundVersion: 0
  property bool fingerprintConfigured: false
  property bool fingerprintUnavailable: false
  property bool authenticatingPassword: false
  property bool authenticatingPin: false
  property string failureMessage: ""
  property int failedAttempts: 0
  property int failedPinAttempts: 0
  property bool inputEnabled: true
  property bool hidePrompt: false
  property bool unlocking: false
  property bool loadBackground: true
  property string passwordText: ""
  property bool syncingPasswordText: false

  property string authMode: "password"
  property bool pinAvailable: false
  property bool pinLockedOut: false
  property int pinLength: PinModel.DEFAULT_PIN_LENGTH
  property bool pinAutoSubmit: true
  property string pinText: ""

  readonly property bool isPinMode: authMode === "pin" && pinAvailable && !pinLockedOut
  readonly property bool canSwitchToPin: pinAvailable && !pinLockedOut
  readonly property bool busy: authenticatingPassword || authenticatingPin
  readonly property string placeholderText: Commons.I18n.t("lock.enterPassword")
  readonly property int fieldWidth: 381
  readonly property int fieldHeight: 67
  readonly property int outlineThickness: 3
  readonly property int fieldFontSize: Math.round(Style.font.heading * 1.125)
  readonly property int passwordDotFontSize: Math.round(Style.font.heading * 1.33)
  readonly property int passwordDotLetterSpacing: Math.round(Style.font.heading * 0.19)
  readonly property int pinBoxWidth: pinLength <= 4 ? 64 : (pinLength <= 6 ? 54 : (pinLength <= 8 ? 46 : 38))
  readonly property int pinBoxHeight: pinLength <= 6 ? 67 : (pinLength <= 8 ? 64 : 58)
  readonly property int pinBoxSpacing: pinLength <= 4 ? 14 : (pinLength <= 6 ? 12 : (pinLength <= 8 ? 10 : 8))
  // Space to keep clear on each side of the field for the fingerprint icon
  // (icon width plus a gap) so the centered dots never run under it.
  readonly property real fingerprintReserve: fingerprintConfigured ? Math.round(fingerprintIcon.implicitWidth + 12) : 0
  // Shrink the dots to fit once the password outgrows the field, so every
  // keystroke stays visible — otherwise long passwords clip with no feedback.
  readonly property real passwordDotScale: dotMetrics.advanceWidth > 0
    ? Math.min(1, (passwordInput.width - 4) / dotMetrics.advanceWidth)
    : 1
  readonly property bool showPasswordCursor: inputEnabled && !authenticatingPassword && failureMessage.length === 0
  readonly property bool errorState: failureMessage.length > 0
  readonly property var inputBorderSpec: errorState
    ? Border.surfaceSpec("lock", "border-error", Commons.Color.lock.borderError, root.outlineThickness, "border-alpha")
    : Border.surfaceSpec("lock", "border-active", Commons.Color.lock.borderActive, root.outlineThickness, "border-alpha")
  readonly property var pinIdleBorderSpec: Border.surfaceSpec("lock", "border-active", Commons.Color.lock.placeholder, 2, "border-alpha")
  readonly property var pinFilledBorderSpec: Border.surfaceSpec("lock", "border-active", Commons.Color.lock.borderActive, 2, "border-alpha")

  // A video wallpaper shows its still poster: nothing plays behind the lock.
  readonly property bool video: Util.isVideoPath(root.backgroundPath)

  signal submitPassword(string password)
  signal passwordTextEdited(string password)
  signal submitPin(string pin)
  signal pinTextEdited(string pin)
  signal toggleAuthModeRequested()
  signal clearFailureRequested()
  signal wakeRequested()

  function forceActiveInputFocus() {
    if (root.isPinMode) pinFocusTrap.forceActiveFocus()
    else passwordInput.forceActiveFocus()
  }

  function forcePasswordFocus() {
    forceActiveInputFocus()
  }

  function clearPassword() {
    passwordTextEdited("")
  }

  // Waking a DPMS-blanked display can stall the compositor for seconds while
  // the monitor modesets, so the wake key's release arrives late and client-side
  // key repeat floods the field with that character. A held key has no business
  // typing a password; only holding Backspace/Delete to clear stays useful.
  function dropsAutoRepeat(key) {
    return key !== Qt.Key_Backspace && key !== Qt.Key_Delete
  }

  function syncPasswordText() {
    if (passwordInput.text === passwordText) return
    syncingPasswordText = true
    passwordInput.text = passwordText
    syncingPasswordText = false
  }

  // The field loses focus while a check is in flight (it is disabled then),
  // and forcing focus onto it would not stick until the check ends.
  function restoreInputFocus() {
    if (!inputEnabled || busy) return
    if (root.isPinMode) {
      if (!pinFocusTrap.activeFocus) pinFocusTrap.forceActiveFocus()
    } else {
      if (passwordInput.enabled && !passwordInput.activeFocus) passwordInput.forceActiveFocus()
    }
  }

  function appendPinDigit(digit) {
    if (!inputEnabled || busy || !isPinMode) return
    var limit = pinAutoSubmit ? pinLength : PinModel.MAX_PIN_LENGTH
    if (pinText.length >= limit) return
    if (failureMessage.length > 0) clearFailureRequested()
    var nextPin = pinText + digit
    pinTextEdited(nextPin)
    wakeRequested()
    if (pinAutoSubmit && nextPin.length >= pinLength) {
      pinAutoSubmitTimer.pendingValue = nextPin
      pinAutoSubmitTimer.restart()
    }
  }

  function triggerPinSubmit(value) {
    var submitted = String(value !== undefined ? value : pinText)
    pinAutoSubmitTimer.stop()
    pinAutoSubmitTimer.pendingValue = ""
    if (submitted.length === 0) return
    submitPin(submitted)
  }

  property real promptOpacity: 0
  property real promptScale: 0.92
  property real promptOffsetY: 14
  property real shakeOffset: 0

  function playEntranceAnimation() {
    if (hidePrompt || unlocking) return
    unlockAnim.stop()
    shakeAnim.stop()
    shakeOffset = 0
    entranceAnim.restart()
  }

  function playShakeAnimation() {
    if (hidePrompt || unlocking) return
    shakeAnim.restart()
  }

  onPasswordTextChanged: syncPasswordText()
  onInputEnabledChanged: {
    if (inputEnabled) Qt.callLater(forceActiveInputFocus)
  }
  onHidePromptChanged: {
    if (hidePrompt) {
      entranceAnim.stop()
      shakeAnim.stop()
      promptOpacity = 0
      promptScale = 0.92
      promptOffsetY = 14
      shakeOffset = 0
    } else if (!unlocking) {
      playEntranceAnimation()
      if (inputEnabled) Qt.callLater(forceActiveInputFocus)
    }
  }
  onUnlockingChanged: {
    if (unlocking) {
      entranceAnim.stop()
      shakeAnim.stop()
      shakeOffset = 0
      unlockAnim.restart()
    } else if (!hidePrompt) {
      playEntranceAnimation()
    }
  }
  onFailedPinAttemptsChanged: {
    if (failedPinAttempts > 0) playShakeAnimation()
  }
  onFailedAttemptsChanged: {
    if (failedAttempts > 0) playShakeAnimation()
  }
  onAuthModeChanged: {
    pinAutoSubmitTimer.stop()
    if (!hidePrompt && !unlocking) playEntranceAnimation()
    if (inputEnabled) Qt.callLater(forceActiveInputFocus)
  }
  onIsPinModeChanged: {
    pinAutoSubmitTimer.stop()
    if (inputEnabled) Qt.callLater(forceActiveInputFocus)
  }
  onBusyChanged: {
    if (!busy && inputEnabled) Qt.callLater(forceActiveInputFocus)
  }

  // A VT switch, which the NVIDIA driver forces around every suspend, takes the
  // keyboard away and Qt drops the field's focus with it. Nothing gives it back
  // when the keyboard returns, so typing went nowhere until the field was clicked.
  Window.onActiveFocusItemChanged: Qt.callLater(restoreInputFocus)
  Component.onCompleted: {
    syncPasswordText()
    if (!hidePrompt) playEntranceAnimation()
    if (inputEnabled) Qt.callLater(forceActiveInputFocus)
  }

  ParallelAnimation {
    id: entranceAnim
    NumberAnimation {
      target: root
      property: "promptOpacity"
      from: 0
      to: 1
      duration: Style.duration(220)
      easing.type: Easing.OutCubic
    }
    NumberAnimation {
      target: root
      property: "promptScale"
      from: 0.90
      to: 1.0
      duration: Style.duration(240)
      easing.type: Easing.OutCubic
    }
    NumberAnimation {
      target: root
      property: "promptOffsetY"
      from: 16
      to: 0
      duration: Style.duration(240)
      easing.type: Easing.OutCubic
    }
  }

  SequentialAnimation {
    id: shakeAnim
    NumberAnimation { target: root; property: "shakeOffset"; to: -14; duration: Style.duration(45); easing.type: Easing.InOutSine }
    NumberAnimation { target: root; property: "shakeOffset"; to: 14; duration: Style.duration(55); easing.type: Easing.InOutSine }
    NumberAnimation { target: root; property: "shakeOffset"; to: -10; duration: Style.duration(50); easing.type: Easing.InOutSine }
    NumberAnimation { target: root; property: "shakeOffset"; to: 10; duration: Style.duration(50); easing.type: Easing.InOutSine }
    NumberAnimation { target: root; property: "shakeOffset"; to: -6; duration: Style.duration(45); easing.type: Easing.InOutSine }
    NumberAnimation { target: root; property: "shakeOffset"; to: 6; duration: Style.duration(45); easing.type: Easing.InOutSine }
    NumberAnimation { target: root; property: "shakeOffset"; to: 0; duration: Style.duration(40); easing.type: Easing.OutCubic }
  }

  ParallelAnimation {
    id: unlockAnim
    NumberAnimation {
      target: root
      property: "promptScale"
      to: 1.06
      duration: Style.duration(200)
      easing.type: Easing.OutCubic
    }
    NumberAnimation {
      target: root
      property: "promptOpacity"
      to: 0
      duration: Style.duration(200)
      easing.type: Easing.OutCubic
    }
  }

  Timer {
    id: pinAutoSubmitTimer
    interval: 60
    repeat: false
    property string pendingValue: ""
    onTriggered: {
      if (!root.inputEnabled || root.busy || !root.isPinMode) return
      if (pendingValue.length >= root.pinLength && root.pinText === pendingValue) {
        root.triggerPinSubmit(pendingValue)
      }
    }
  }

  // Measures the masked password at full size; passwordDotScale compares this
  // against the field width to decide how far the dots must shrink to fit.
  TextMetrics {
    id: dotMetrics
    font.family: Style.font.family
    font.pixelSize: root.passwordDotFontSize
    font.letterSpacing: root.passwordDotLetterSpacing
    text: "●".repeat(passwordInput.text.length)
  }

  Rectangle {
    anchors.fill: parent
    color: Commons.Color.background

    BackgroundMedia {
      id: wallpaper
      objectName: "lockWallpaper"
      anchors.fill: parent
      path: root.loadBackground ? (root.video ? root.videoPosterPath : root.backgroundPath) : ""
      version: root.backgroundVersion
      cached: true
      constrainDecode: true
      decodeSize: Qt.size(width, height)
    }

    MultiEffect {
      anchors.fill: wallpaper
      source: wallpaper
      autoPaddingEnabled: false
      blurEnabled: root.loadBackground && wallpaper.ready
      blur: 0.45
      blurMax: 32
      blurMultiplier: 0.75
      contrast: -0.04
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      onClicked: { root.wakeRequested(); root.forceActiveInputFocus() }
      onPositionChanged: root.wakeRequested()
    }

    // Invisible keyboard focus target for PIN mode so digits work reliably
    // regardless of active IME state (e.g. Hangul/CJK).
    Item {
      id: pinFocusTrap
      width: 1
      height: 1
      focus: root.isPinMode && root.inputEnabled

      Keys.onPressed: function(event) {
        if (!root.isPinMode) return
        root.wakeRequested()

        if (event.isAutoRepeat && root.dropsAutoRepeat(event.key)) {
          event.accepted = true
          return
        }

        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
          if (!root.busy) root.toggleAuthModeRequested()
          event.accepted = true
          return
        }

        if (root.busy || !root.inputEnabled) {
          event.accepted = true
          return
        }

        if (event.key === Qt.Key_Escape || ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_U)) {
          pinAutoSubmitTimer.stop()
          root.pinTextEdited("")
          event.accepted = true
          return
        }

        if (event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete) {
          pinAutoSubmitTimer.stop()
          if (root.pinText.length > 0) {
            root.pinTextEdited(root.pinText.slice(0, -1))
          }
          event.accepted = true
          return
        }

        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
          if (root.pinText.length > 0) root.triggerPinSubmit(root.pinText)
          event.accepted = true
          return
        }

        var blockedMods = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)
        if (!blockedMods) {
          var digit = PinModel.digitFromKey(event.key)
          if (digit.length === 1) {
            root.appendPinDigit(digit)
            event.accepted = true
            return
          }
        }
      }
    }

    // Center lock column: either PIN digit boxes or standard Password field,
    // followed by status message and mode switch pill.
    Item {
      id: centerAnchor
      anchors.centerIn: parent
      anchors.horizontalCenterOffset: root.shakeOffset
      anchors.verticalCenterOffset: root.promptOffsetY
      width: Math.max(root.fieldWidth, pinBoxRow.implicitWidth)
      height: root.fieldHeight
      visible: !root.hidePrompt
      opacity: root.promptOpacity
      scale: root.promptScale

      // --- PIN MODE UI ---
      Row {
        id: pinBoxRow
        anchors.centerIn: parent
        spacing: root.pinBoxSpacing
        visible: root.isPinMode
        opacity: root.authenticatingPin ? 0.72 : 1.0

        Behavior on opacity {
          NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
        }

        Repeater {
          model: root.pinLength

          BorderSurface {
            required property int index
            readonly property bool filled: index < root.pinText.length
            readonly property bool activeSlot: index === root.pinText.length && root.inputEnabled && !root.authenticatingPin

            width: root.pinBoxWidth
            height: root.pinBoxHeight
            color: Commons.Color.lock.background
            radius: Style.cornerRadius
            borderSpec: root.errorState
              ? root.inputBorderSpec
              : ((root.unlocking || activeSlot) ? root.inputBorderSpec : (filled ? root.pinFilledBorderSpec : root.pinIdleBorderSpec))

            // Filled PIN dot
            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: "\u25CF"
              color: Commons.Color.lock.text
              font.family: Style.font.family
              font.pixelSize: Math.round(root.passwordDotFontSize * (root.pinLength > 6 ? 0.85 : 1.0))
              opacity: parent.filled ? 1 : 0
              scale: parent.filled ? 1 : 0.95

              Behavior on opacity {
                NumberAnimation { duration: Style.duration(110); easing.type: Easing.OutCubic }
              }
              Behavior on scale {
                NumberAnimation { duration: Style.duration(120); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
              }
            }

            // Subtle caret bar on next digit slot
            Rectangle {
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.bottom: parent.bottom
              anchors.bottomMargin: 12
              width: Math.round(parent.width * 0.36)
              height: 2
              radius: 1
              color: Commons.Color.lock.text
              opacity: parent.activeSlot && !root.errorState ? 0.55 : 0

              Behavior on opacity {
                NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
              }
            }

            MouseArea {
              anchors.fill: parent
              onClicked: {
                root.wakeRequested()
                root.forceActiveInputFocus()
              }
            }
          }
        }
      }

      // --- PASSWORD MODE UI (stock Omarchy look) ---
      BorderSurface {
        id: inputField
        width: root.fieldWidth
        height: root.fieldHeight
        anchors.centerIn: parent
        visible: !root.isPinMode
        color: Commons.Color.lock.background
        borderSpec: root.inputBorderSpec
        radius: Style.cornerRadius
        clip: true

        TextInput {
          id: passwordInput
          anchors.fill: parent
          anchors.topMargin: inputField.borderTop
          anchors.rightMargin: inputField.borderRight + 18 + root.fingerprintReserve
          anchors.bottomMargin: inputField.borderBottom
          anchors.leftMargin: inputField.borderLeft + 18 + root.fingerprintReserve
          verticalAlignment: TextInput.AlignVCenter
          horizontalAlignment: TextInput.AlignHCenter
          activeFocusOnPress: true
          clip: true
          enabled: !root.isPinMode && root.inputEnabled && !root.authenticatingPassword
          readOnly: root.authenticatingPassword
          echoMode: TextInput.Password
          passwordCharacter: "\u25CF"
          passwordMaskDelay: 0
          color: Commons.Color.lock.text
          selectionColor: Commons.Color.lock.selection
          selectedTextColor: Commons.Color.lock.text
          font.family: Style.font.family
          font.pixelSize: text.length > 0 ? Math.max(1, Math.floor(root.passwordDotFontSize * root.passwordDotScale)) : root.fieldFontSize
          font.letterSpacing: text.length > 0 ? root.passwordDotLetterSpacing * root.passwordDotScale : 0
          cursorVisible: activeFocus && root.showPasswordCursor && text.length > 0
          cursorDelegate: Rectangle {
            width: 2
            color: Commons.Color.lock.text
            visible: passwordInput.cursorVisible
          }

          onTextChanged: {
            if (!root.syncingPasswordText) root.passwordTextEdited(text)
            if (text.length > 0) {
              root.wakeRequested()
            }
            if (text.length > 0 && root.failureMessage.length > 0) root.clearFailureRequested()
          }

          onAccepted: {
            var submitted = root.passwordText
            root.passwordTextEdited("")
            if (submitted.length > 0) root.submitPassword(submitted)
          }

          Keys.onPressed: function(event) {
            root.wakeRequested()
            if (event.isAutoRepeat && root.dropsAutoRepeat(event.key)) {
              event.accepted = true
              return
            }
            if ((event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) && root.canSwitchToPin && !root.busy) {
              root.toggleAuthModeRequested()
              event.accepted = true
              return
            }
            if (event.key === Qt.Key_Escape || (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_U)) {
              root.passwordTextEdited("")
              event.accepted = true
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          anchors.fill: passwordInput
          text: root.authenticatingPassword ? Commons.I18n.t("lock.checking") : (root.failureMessage.length > 0 ? root.failureMessage : root.placeholderText)
          visible: passwordInput.text.length === 0
          color: root.authenticatingPassword ? Commons.Color.lock.text : (root.failureMessage.length > 0 ? Commons.Color.lock.textError : Commons.Color.lock.placeholder)
          font.family: Style.font.family
          font.pixelSize: root.fieldFontSize
          font.italic: !root.authenticatingPassword && root.failureMessage.length > 0
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          elide: Text.ElideRight
        }

        Text {
          id: fingerprintIcon
          objectName: "fingerprintIndicator"
          textFormat: Text.PlainText
          anchors.right: parent.right
          anchors.rightMargin: inputField.borderRight + 18
          anchors.verticalCenter: parent.verticalCenter
          visible: root.fingerprintConfigured
          text: root.fingerprintUnavailable ? "󰺱" : "󰈷"
          color: root.fingerprintUnavailable ? Commons.Color.lock.textError : Commons.Color.lock.placeholder
          font.family: Style.font.family
          font.pixelSize: Math.round(root.fieldFontSize * 1.1)
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
        }
      }
    }

    // Status / prompt line below PIN boxes (and lockout message in password mode when typing)
    Column {
      id: footerColumn
      anchors.top: centerAnchor.bottom
      anchors.topMargin: 18
      anchors.horizontalCenter: centerAnchor.horizontalCenter
      spacing: 10
      visible: !root.hidePrompt
      opacity: root.promptOpacity

      Text {
        id: pinStatusText
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        visible: root.isPinMode
        text: root.authenticatingPin
          ? strings.t("pin.checking")
          : (root.failureMessage.length > 0
            ? root.failureMessage
            : (root.pinText.length > 0 && !root.pinAutoSubmit
              ? strings.t("pin.pressEnter")
              : strings.t("pin.placeholder")))
        color: root.authenticatingPin
          ? Commons.Color.lock.text
          : (root.failureMessage.length > 0 ? Commons.Color.lock.textError : Commons.Color.lock.placeholder)
        font.family: Style.font.family
        font.pixelSize: Style.font.heading
        font.italic: !root.authenticatingPin && root.failureMessage.length > 0
        horizontalAlignment: Text.AlignHCenter
      }

      // Mode switch pill (Tab / Click)
      Rectangle {
        id: modeSwitchPill
        anchors.horizontalCenter: parent.horizontalCenter
        visible: root.pinAvailable && (root.isPinMode || root.canSwitchToPin)
        implicitWidth: modeSwitchLabel.implicitWidth + 24
        implicitHeight: modeSwitchLabel.implicitHeight + 12
        radius: Style.cornerRadius
        color: modeSwitchMouse.containsMouse ? Commons.Color.lock.background : "transparent"
        opacity: modeSwitchMouse.containsMouse ? 1.0 : 0.78

        Behavior on opacity {
          NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
        }

        Text {
          id: modeSwitchLabel
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: root.isPinMode ? strings.t("pin.switchToPassword") : strings.t("pin.switchToPin")
          color: modeSwitchMouse.containsMouse ? Commons.Color.lock.text : Commons.Color.lock.placeholder
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          horizontalAlignment: Text.AlignHCenter
        }

        MouseArea {
          id: modeSwitchMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            root.wakeRequested()
            if (!root.busy) root.toggleAuthModeRequested()
          }
        }
      }

      Text {
        objectName: "fingerprintUnavailableNotice"
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        visible: root.fingerprintConfigured && root.fingerprintUnavailable
        text: Commons.I18n.t("lock.fingerprintUnavailable")
        color: Commons.Color.lock.textError
        font.family: Style.font.family
        font.pixelSize: Style.font.heading
        font.italic: true
        horizontalAlignment: Text.AlignHCenter
      }
    }
  }
}
