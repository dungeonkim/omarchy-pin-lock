import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "FingerprintModel.js" as FingerprintModel
import "PinModel.js" as PinModel

Item {
  id: root

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  property var shell: null
  property string omarchyPath: ""

  readonly property string home: Quickshell.env("HOME")
  readonly property string stateHome: home + "/.local/state"
  readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (home + "/.config")
  readonly property string userName: Quickshell.env("USER") || Quickshell.env("LOGNAME")
  readonly property string currentBackgroundLink: stateHome + "/omarchy/current/background"
  readonly property string pinConfigPath: configHome + "/omarchy/pinlock.json"

  property bool lockRequested: false
  property bool pendingSessionLock: false
  property bool preparingForSleep: false
  property double sleepPreparedAtMs: 0
  property bool unlocking: false
  property bool authenticatingPassword: false
  property bool authenticatingPin: false
  property bool fingerprintAuthenticating: false
  property bool passwordPamConfigured: false
  property bool pinPamConfigured: false
  property bool pinEnrolled: false
  property bool pinConfigEnabled: true
  property int pinLength: PinModel.DEFAULT_PIN_LENGTH
  property bool pinAutoSubmit: true
  property bool pinLockOnBoot: false
  property bool bootLockPending: false
  property bool bootLockCompleted: false
  property string authMode: "password"
  property bool pinLockedOut: false
  property int failedPinAttempts: 0
  property string enteredPin: ""
  property string pendingPin: ""

  property bool fingerprintConfigured: false
  property int fingerprintUnreachedStreak: 0
  property bool fingerprintAttemptReachedDevice: false
  property bool fingerprintAttemptFastError: false
  property double fingerprintAttemptPromptedAtMs: 0
  property double fingerprintLastNudgeMs: 0
  property double fingerprintLastSettleMs: 0
  property double fingerprintResumedAtMs: 0
  property int fingerprintProbeStreak: 0
  property bool fingerprintPaused: false
  property bool fingerprintSleptWhilePaused: false
  property double fingerprintRetryDueMs: 0
  property int fingerprintRetryBackoffMs: 0
  property int knownScreenCount: 0
  property bool previewVisible: false
  property string previewAuthMode: "pin"
  property string enteredPassword: ""
  property string pendingPassword: ""
  property string failureMessage: ""
  property int failedAttempts: 0
  property string backgroundPath: ""
  property string videoPosterPath: ""
  property int backgroundVersion: 0
  property string backgroundSignature: ""
  property string lastEvent: "init"
  property string lastEventAt: ""
  readonly property bool videoBackground: Util.isVideoPath(backgroundPath)
  property bool strandedLock: false
  property bool strandedLockResolved: false

  readonly property bool pinAvailable: pinPamConfigured && pinEnrolled && pinConfigEnabled
  readonly property bool locked: lockRequested || sessionLock.locked || sessionLock.secure

  function currentlyLocked() {
    return lockRequested || sessionLock.locked || sessionLock.secure
  }
  readonly property bool authenticating: authenticatingPassword || authenticatingPin || fingerprintAuthenticating
  readonly property bool fingerprintUnavailable: FingerprintModel.isUnavailable(fingerprintProbeStreak) || (fingerprintConfigured && (!fingerprintAttemptReachedDevice || fingerprintAttemptFastError) && FingerprintModel.isUnavailable(fingerprintUnreachedStreak))

  function realScreenCount() {
    var screens = Quickshell.screens || []
    var count = 0

    for (var i = 0; i < screens.length; i++) {
      var screen = screens[i]
      if (screen && screen.name && screen.width > 0 && screen.height > 0) count += 1
    }

    return count
  }

  function hasRealScreen() {
    return realScreenCount() > 0
  }

  function queueSessionLock() {
    pendingSessionLock = true
    if (!sessionLockStabilizeTimer.running) logEvent("lock-pending: screen-stabilizing")
    sessionLockStabilizeTimer.restart()
    if (!pendingSessionLockTimer.running) pendingSessionLockTimer.start()
  }

  function requestSessionLock() {
    if (!lockRequested || sessionLock.locked || sessionLock.secure) return
    if (sessionLockStabilizeTimer.running) return

    if (!hasRealScreen()) {
      if (!pendingSessionLock || lastEvent !== "lock-pending: no-real-screen") logEvent("lock-pending: no-real-screen")
      pendingSessionLock = true
      if (!pendingSessionLockTimer.running) pendingSessionLockTimer.start()
      return
    }

    pendingSessionLock = false
    pendingSessionLockTimer.stop()
    sessionLock.locked = true
  }

  function checkStrandedLock() {
    if (strandedLockResolved || strandedLockCheckProc.running) return

    if (currentlyLocked()) {
      strandedLockResolved = true
      return
    }

    strandedLockCheckProc.running = true
  }

  function recoverStrandedLock() {
    if (!strandedLock || currentlyLocked() || !passwordPamConfigured) return

    strandedLock = false
    logEvent("lock-stranded: recovering")
    beginLock()
  }

  function refreshBackground() {
    if (!readlinkProc.running) readlinkProc.running = true
  }

  function refreshPoster() {
    if (!root.videoBackground) {
      root.videoPosterPath = ""
      return
    }
    if (posterProc.running) return
    posterProc.sourcePath = root.backgroundPath
    posterProc.running = true
  }

  function refreshFingerprintStatus() {
    if (!fingerprintCheckProc.running) fingerprintCheckProc.running = true
  }

  function refreshPinStatus() {
    pinConfigView.reload()
    if (!pinCheckProc.running) pinCheckProc.running = true
  }

  function applyPinConfig(text) {
    var cfg = PinModel.parseConfig(text)
    pinConfigEnabled = cfg.enabled
    pinLength = cfg.pinLength
    pinAutoSubmit = cfg.autoSubmit
    pinLockOnBoot = cfg.lockOnBoot
    syncAuthModeWithAvailability()
    maybeLockOnBoot()
  }

  function maybeLockOnBoot() {
    if (bootLockCompleted || !pinLockOnBoot || !passwordPamConfigured) return
    if (bootLockPending) {
      attemptBootLock()
      return
    }
    if (!bootLockCheckProc.running) {
      bootLockCheckProc.running = true
    }
  }

  function attemptBootLock() {
    if (bootLockCompleted || !pinLockOnBoot || !passwordPamConfigured) {
      bootLockRetryTimer.stop()
      return
    }
    if (sessionLock.secure) {
      if (!bootLockMarkProc.running) bootLockMarkProc.running = true
      return
    }
    if (!bootLockRetryTimer.running) bootLockRetryTimer.start()
    if (!currentlyLocked()) {
      logEvent("lock-on-boot")
      beginLock()
    } else {
      requestSessionLock()
    }
  }

  function syncAuthModeWithAvailability() {
    if (!pinAvailable || pinLockedOut) {
      if (authMode === "pin") {
        authMode = "password"
        enteredPin = ""
      }
      return
    }
    // If we just locked and the user hasn't started typing a password yet,
    // upgrade into PIN mode once async probe confirms enrollment.
    if (lockRequested && authMode === "password" && enteredPassword.length === 0 && !authenticatingPassword && failedAttempts === 0) {
      authMode = "pin"
    }
  }

  function toggleAuthMode() {
    if (authenticatingPin || authenticatingPassword || unlocking) return
    if (authMode === "pin") {
      authMode = "password"
      enteredPin = ""
      failureMessage = ""
      logEvent("auth-mode=password")
    } else if (pinAvailable && !pinLockedOut) {
      authMode = "pin"
      enteredPassword = ""
      failureMessage = ""
      logEvent("auth-mode=pin")
    }
    runWake()
  }

  function applyFingerprintProbe(text) {
    var status = FingerprintModel.classifyProbe(text)
    if (status === "unknown") {
      if (fingerprintConfigured) return
      fingerprintProbeStreak += 1
      if (lockRequested) {
        fingerprintRecheckTimer.interval = FingerprintModel.retryDelayMs(fingerprintProbeStreak)
        fingerprintRecheckTimer.restart()
      }
      return
    }
    fingerprintProbeStreak = 0
    fingerprintRecheckTimer.stop()
    fingerprintConfigured = status === "yes"
    if (lockRequested && fingerprintConfigured) {
      if (!fingerprintRetryTimer.running) startFingerprint()
    } else if (!fingerprintConfigured) {
      if (fingerprintPam.active) fingerprintPam.abort()
      settleFingerprintAttempt()
      fingerprintRetryTimer.stop()
    }
  }

  function logEvent(event) {
    lastEvent = event
    lastEventAt = new Date().toISOString()
    console.log("omarchy lock " + lastEventAt + " " + event)
  }

  function resetAuthenticationState() {
    enteredPassword = ""
    pendingPassword = ""
    enteredPin = ""
    pendingPin = ""
    failureMessage = ""
    failedAttempts = 0
    failedPinAttempts = 0
    pinLockedOut = false
    authenticatingPassword = false
    authenticatingPin = false
    unlocking = false
    unlockAnimationTimer.stop()
    fingerprintAuthenticating = false
    fingerprintUnreachedStreak = 0
    fingerprintAttemptFastError = false
    fingerprintAttemptPromptedAtMs = 0
    fingerprintLastNudgeMs = 0
    fingerprintLastSettleMs = 0
    fingerprintResumedAtMs = 0
    fingerprintProbeStreak = 0
    fingerprintPaused = false
    fingerprintSleptWhilePaused = false
    fingerprintRecheckTimer.stop()
    fingerprintRetryTimer.stop()
    fingerprintReachTimer.stop()
    fingerprintResumeTimer.stop()
    if (passwordPam.active) passwordPam.abort()
    if (pinPam.active) pinPam.abort()
    if (fingerprintPam.active) fingerprintPam.abort()
  }

  function beginLock() {
    if (!passwordPamConfigured) {
      logEvent("lock-denied: missing-pam")
      return false
    }

    resetAuthenticationState()
    authMode = pinAvailable ? "pin" : "password"
    lockRequested = true
    armBlankTimer()
    logEvent("lock-requested mode=" + authMode)
    queueSessionLock()

    Qt.callLater(function() {
      root.refreshBackground()
      root.refreshFingerprintStatus()
      root.refreshPinStatus()
    })

    return true
  }

  function beginUnlock() {
    if (!root.currentlyLocked() || root.unlocking) return

    root.unlocking = true
    idleBlankTimer.stop()
    if (fingerprintPam.active) fingerprintPam.abort()
    logEvent("unlocking")
    unlockAnimationTimer.restart()
  }

  function finishUnlock() {
    if (!root.currentlyLocked()) return

    unlockAnimationTimer.stop()
    unlocking = false
    lockRequested = false
    pendingSessionLock = false
    preparingForSleep = false
    sleepHideResetTimer.stop()
    sessionLockStabilizeTimer.stop()
    pendingSessionLockTimer.stop()
    resetAuthenticationState()
    idleBlankTimer.stop()
    sessionLock.locked = false
    logEvent("unlocked")
    runWake()
  }

  function armBlankTimer(delayMs) {
    idleBlankTimer.interval = delayMs || idleBlankTimer.idleMs
    idleBlankTimer.armedAt = Date.now()
    idleBlankTimer.restart()
  }

  function runWake() {
    if (preparingForSleep && (Date.now() - sleepPreparedAtMs) > 2000) {
      preparingForSleep = false
      sleepHideResetTimer.stop()
    }
    if (!wakeProcess.running) wakeProcess.running = true
    if (lockRequested && !unlocking) armBlankTimer()
    resumeFingerprint()
    nudgeFingerprint()
  }

  function pauseFingerprint() {
    if (fingerprintPaused) return
    fingerprintPaused = true
    fingerprintRetryTimer.stop()
  }

  function resumeFingerprint() {
    if (!fingerprintPaused) return
    fingerprintPaused = false
    if (fingerprintSleptWhilePaused) {
      fingerprintSleptWhilePaused = false
      noteFingerprintResumed()
      fingerprintRetryBackoffMs = FingerprintModel.MATCH_RETRY_MS
      fingerprintRetryTimer.interval = FingerprintModel.MATCH_RETRY_MS
    } else {
      fingerprintRetryTimer.interval = Math.max(FingerprintModel.MATCH_RETRY_MS, fingerprintRetryDueMs - Date.now())
    }
    if (lockRequested && fingerprintConfigured && !fingerprintAuthenticating) fingerprintRetryTimer.restart()
  }

  function noteSleepRequested() {
    if (!lockRequested || !fingerprintPaused) return
    fingerprintResumeTimer.ticksLeft = 20
    fingerprintResumeTimer.lastTickMs = Date.now()
    fingerprintResumeTimer.restart()
  }

  function nudgeFingerprint() {
    if (!lockRequested) return
    if (!fingerprintConfigured && fingerprintRecheckTimer.running) {
      var now = Date.now()
      if (FingerprintModel.shouldNudge(now, fingerprintLastNudgeMs, now - FingerprintModel.IDLE_CLEAR_MS, fingerprintRecheckTimer.interval)) {
        fingerprintLastNudgeMs = now
        fingerprintRecheckTimer.interval = FingerprintModel.MATCH_RETRY_MS
        fingerprintRecheckTimer.restart()
      }
      return
    }
    if (!fingerprintConfigured) return
    if (fingerprintPam.active || fingerprintAuthenticating) return
    if (!fingerprintRetryTimer.running) return
    var now = Date.now()
    if (!FingerprintModel.shouldNudge(now, fingerprintLastNudgeMs, fingerprintLastSettleMs, fingerprintRetryBackoffMs)) return
    fingerprintLastNudgeMs = now
    armFingerprintRetry(FingerprintModel.MATCH_RETRY_MS)
  }

  function armFingerprintRetry(delayMs) {
    fingerprintRetryTimer.interval = delayMs
    fingerprintRetryBackoffMs = delayMs
    fingerprintRetryDueMs = Date.now() + delayMs
    if (!fingerprintPaused) fingerprintRetryTimer.restart()
  }

  function noteFingerprintResumed() {
    var now = Date.now()
    if (FingerprintModel.inResumeGrace(now, fingerprintResumedAtMs)) return
    logEvent("fingerprint-resume: streak=" + fingerprintUnreachedStreak)
    fingerprintResumedAtMs = now
    fingerprintUnreachedStreak = 0
  }

  function restartFingerprintAfterSleep() {
    noteFingerprintResumed()
    if (fingerprintAuthenticating || fingerprintPam.active) {
      if (fingerprintPam.active) fingerprintPam.abort()
      settleFingerprintAttempt()
      return
    }
    if (!fingerprintRetryTimer.running) return
    armFingerprintRetry(FingerprintModel.MATCH_RETRY_MS)
  }

  function runBlank() {
    pauseFingerprint()
    if (!blankProcess.running) blankProcess.running = true
  }

  function submitPassword(value) {
    var password = String(value || "")
    if (!lockRequested || unlocking || authenticatingPassword || authenticatingPin || password.length === 0) return

    runWake()
    pendingPassword = password
    failureMessage = ""
    authenticatingPassword = true

    if (!passwordPam.start()) {
      handlePasswordFailure()
      return
    }

    Qt.callLater(respondToPasswordPrompt)
  }

  function respondToPasswordPrompt() {
    if (!authenticatingPassword || !passwordPam.active || !passwordPam.responseRequired) return
    passwordPam.respond(pendingPassword)
  }

  function handlePasswordFailure() {
    if (!lockRequested) return

    authenticatingPassword = false
    enteredPassword = ""
    pendingPassword = ""
    failedAttempts += 1
    failureMessage = Commons.I18n.t("lock.authenticationFailed").arg(Commons.I18n.formatNumber(failedAttempts))
    runWake()
  }

  function submitPin(value) {
    var pin = String(value || "")
    if (!lockRequested || unlocking || authenticatingPin || authenticatingPassword || pin.length === 0) return
    if (!pinAvailable || pinLockedOut) {
      authMode = "password"
      return
    }

    runWake()
    pendingPin = pin
    failureMessage = ""
    authenticatingPin = true

    if (!pinPam.start()) {
      handlePinFailure()
      return
    }

    Qt.callLater(respondToPinPrompt)
  }

  function respondToPinPrompt() {
    if (!authenticatingPin || !pinPam.active || !pinPam.responseRequired) return
    pinPam.respond(pendingPin)
  }

  function handlePinFailure() {
    if (!lockRequested) return

    authenticatingPin = false
    enteredPin = ""
    pendingPin = ""
    failedPinAttempts += 1

    if (failedPinAttempts >= PinModel.MAX_PIN_FAILURES) {
      pinLockedOut = true
      authMode = "password"
      failureMessage = strings.t("pin.lockedOut")
      logEvent("pin-lockout: switching-to-password")
    } else {
      failureMessage = strings.t("pin.failed").arg(Commons.I18n.formatNumber(failedPinAttempts))
    }

    runWake()
  }

  function startFingerprint() {
    if (!lockRequested || !sessionLock.secure || !fingerprintConfigured || fingerprintPaused) return
    if (fingerprintPam.active || fingerprintAuthenticating) return

    fingerprintAuthenticating = true
    fingerprintAttemptReachedDevice = false
    fingerprintAttemptFastError = false
    fingerprintAttemptPromptedAtMs = 0
    if (!fingerprintPam.start()) {
      settleFingerprintAttempt()
      refreshFingerprintStatus()
      return
    }
    fingerprintReachTimer.restart()
  }

  function noteFingerprintReachedDevice() {
    if (fingerprintAttemptReachedDevice) return
    fingerprintAttemptReachedDevice = true
    fingerprintAttemptPromptedAtMs = Date.now()
    fingerprintReachTimer.stop()
  }

  function timeoutFingerprintReach() {
    logEvent("fingerprint-reach-timeout")
    if (fingerprintPam.active) fingerprintPam.abort()
    settleFingerprintAttempt()
  }

  function settleFingerprintAttempt(deviceError) {
    if (!fingerprintAuthenticating) return
    fingerprintAuthenticating = false
    fingerprintReachTimer.stop()
    if (!lockRequested || !fingerprintConfigured) return

    var now = Date.now()
    fingerprintAttemptFastError = !!deviceError && fingerprintAttemptReachedDevice && now - fingerprintAttemptPromptedAtMs < FingerprintModel.FAST_ERROR_MS
    var usableAttempt = fingerprintAttemptReachedDevice && !fingerprintAttemptFastError
    if (!usableAttempt && fingerprintSleepWatch.running
        && FingerprintModel.spannedSleep(now - fingerprintSleepWatch.lastTickMs, fingerprintSleepWatch.interval)) {
      noteFingerprintResumed()
    }

    var previousStreak = fingerprintUnreachedStreak
    var inGrace = FingerprintModel.inResumeGrace(now, fingerprintResumedAtMs)
    fingerprintUnreachedStreak = FingerprintModel.nextStreak(previousStreak, usableAttempt, inGrace)
    if (!usableAttempt) {
      var crossed = !FingerprintModel.isUnavailable(previousStreak) && FingerprintModel.isUnavailable(fingerprintUnreachedStreak)
      logEvent((crossed ? "fingerprint-unavailable" : "fingerprint-unreached") + ": streak=" + fingerprintUnreachedStreak)
    } else if (previousStreak > 0) {
      logEvent("fingerprint-recovered: streak=" + previousStreak)
    }
    fingerprintLastSettleMs = now
    armFingerprintRetry(FingerprintModel.retryDelayMs(fingerprintUnreachedStreak))
  }

  function handleFingerprintFinished(result) {
    if (result === PamResult.Success && lockRequested) {
      if (fingerprintUnreachedStreak > 0) logEvent("fingerprint-recovered: streak=" + fingerprintUnreachedStreak)
      beginUnlock()
    } else {
      settleFingerprintAttempt(result === PamResult.Error)
    }
  }

  WlSessionLock {
    id: sessionLock

    locked: false

    onSecureStateChanged: {
      root.logEvent("secure=" + secure)
      if (secure) {
        root.pendingSessionLock = false
        sessionLockStabilizeTimer.stop()
        pendingSessionLockTimer.stop()
        if (root.bootLockPending && !root.bootLockCompleted && !bootLockMarkProc.running) {
          bootLockMarkProc.running = true
        }
        root.startFingerprint()
      }
    }

    onLockStateChanged: {
      root.logEvent("session-locked=" + locked)

      if (locked) {
        root.pendingSessionLock = false
        sessionLockStabilizeTimer.stop()
        pendingSessionLockTimer.stop()
      }

      if (!locked && root.lockRequested) {
        root.lockRequested = false
        root.pendingSessionLock = false
        sessionLockStabilizeTimer.stop()
        pendingSessionLockTimer.stop()
        root.resetAuthenticationState()
        root.runWake()
      }
    }

    WlSessionLockSurface {
      id: lockSurface
      Binding { target: lockSurface.contentItem; property: "LayoutMirroring.enabled"; value: Commons.I18n.rightToLeft }
      Binding { target: lockSurface.contentItem; property: "LayoutMirroring.childrenInherit"; value: true }

      color: Commons.Color.background

      LockView {
        id: lockView
        anchors.fill: parent
        backgroundPath: root.backgroundPath
        videoPosterPath: root.videoPosterPath
        backgroundVersion: root.backgroundVersion
        fingerprintConfigured: root.fingerprintConfigured || root.fingerprintUnavailable
        fingerprintUnavailable: root.fingerprintUnavailable
        authenticatingPassword: root.authenticatingPassword
        authenticatingPin: root.authenticatingPin
        failureMessage: root.failureMessage
        failedAttempts: root.failedAttempts
        failedPinAttempts: root.failedPinAttempts
        inputEnabled: root.lockRequested && !root.unlocking && !root.preparingForSleep
        hidePrompt: root.preparingForSleep
        unlocking: root.unlocking
        loadBackground: root.locked
        passwordText: root.enteredPassword
        authMode: root.authMode
        pinAvailable: root.pinAvailable
        pinLockedOut: root.pinLockedOut
        pinLength: root.pinLength
        pinAutoSubmit: root.pinAutoSubmit
        pinText: root.enteredPin
        onPasswordTextEdited: function(password) { root.enteredPassword = password }
        onSubmitPassword: function(password) { root.submitPassword(password) }
        onPinTextEdited: function(pin) { root.enteredPin = pin }
        onSubmitPin: function(pin) { root.submitPin(pin) }
        onToggleAuthModeRequested: root.toggleAuthMode()
        onClearFailureRequested: root.failureMessage = ""
        onWakeRequested: root.runWake()
      }
    }
  }

  PanelWindow {
    id: previewWindow
    Binding { target: previewWindow.contentItem; property: "LayoutMirroring.enabled"; value: Commons.I18n.rightToLeft }
    Binding { target: previewWindow.contentItem; property: "LayoutMirroring.childrenInherit"; value: true }

    visible: root.previewVisible
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "omarchy-lock-preview"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    LockView {
      anchors.fill: parent
      backgroundPath: root.backgroundPath
      videoPosterPath: root.videoPosterPath
      backgroundVersion: root.backgroundVersion
      fingerprintConfigured: root.fingerprintConfigured || root.fingerprintUnavailable
      fingerprintUnavailable: root.fingerprintUnavailable
      authenticatingPassword: false
      authenticatingPin: false
      failureMessage: ""
      failedAttempts: 0
      failedPinAttempts: 0
      inputEnabled: false
      hidePrompt: !root.previewVisible
      unlocking: false
      loadBackground: root.previewVisible
      passwordText: ""
      authMode: root.previewAuthMode
      pinAvailable: true
      pinLockedOut: false
      pinLength: root.pinLength
      pinAutoSubmit: root.pinAutoSubmit
      pinText: ""
    }

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      onClicked: root.previewVisible = false
    }

    Item {
      focus: root.previewVisible
      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape) {
          root.previewVisible = false
          event.accepted = true
        } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
          root.previewAuthMode = root.previewAuthMode === "pin" ? "password" : "pin"
          event.accepted = true
        }
      }
    }
  }

  PamContext {
    id: passwordPam
    config: "omarchy-lock-password"
    user: root.userName

    onResponseRequiredChanged: root.respondToPasswordPrompt()
    onPamMessage: root.respondToPasswordPrompt()

    onCompleted: function(result) {
      root.authenticatingPassword = false
      root.pendingPassword = ""

      if (!root.lockRequested) return
      if (result === PamResult.Success) root.beginUnlock()
      else root.handlePasswordFailure()
    }

    onError: function(error) {
      root.handlePasswordFailure()
    }
  }

  PamContext {
    id: pinPam
    config: "omarchy-lock-pin"
    user: root.userName

    onResponseRequiredChanged: root.respondToPinPrompt()
    onPamMessage: root.respondToPinPrompt()

    onCompleted: function(result) {
      root.authenticatingPin = false
      root.pendingPin = ""

      if (!root.lockRequested) return
      if (result === PamResult.Success) root.beginUnlock()
      else root.handlePinFailure()
    }

    onError: function(error) {
      root.handlePinFailure()
    }
  }

  PamContext {
    id: fingerprintPam
    config: "omarchy-lock-fingerprint"
    user: root.userName

    onPamMessage: {
      if (!messageIsError) root.noteFingerprintReachedDevice()
    }

    onCompleted: function(result) {
      root.handleFingerprintFinished(result)
    }

    onError: function(error) {
      root.settleFingerprintAttempt(true)
    }
  }

  readonly property string lockWallpaperPath: videoBackground ? videoPosterPath : backgroundPath
  readonly property string lockWallpaperUrl: lockWallpaperPath && !Util.isVideoPath(lockWallpaperPath)
    ? Util.fileUrl(lockWallpaperPath) + (backgroundVersion ? "?v=" + backgroundVersion : "")
    : ""

  Variants {
    model: Quickshell.screens

    Image {
      required property var modelData
      visible: false
      source: root.lockWallpaperUrl
      sourceSize.width: modelData.width
      sourceSize.height: modelData.height
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      cache: true
    }
  }

  Timer {
    id: fingerprintRetryTimer
    interval: FingerprintModel.MATCH_RETRY_MS
    repeat: false
    onTriggered: root.startFingerprint()
  }

  Timer {
    id: fingerprintSleepWatch
    interval: 1000
    repeat: true
    running: root.lockRequested && root.fingerprintConfigured && (!root.fingerprintPaused || root.fingerprintAuthenticating)
    property double lastTickMs: 0
    onRunningChanged: lastTickMs = Date.now()
    onTriggered: {
      var now = Date.now()
      var slept = FingerprintModel.spannedSleep(now - lastTickMs, interval)
      lastTickMs = now
      if (slept) root.restartFingerprintAfterSleep()
    }
  }

  Timer {
    id: fingerprintResumeTimer
    interval: 1000
    repeat: true
    property int ticksLeft: 0
    property double lastTickMs: 0
    onTriggered: {
      var now = Date.now()
      var slept = FingerprintModel.spannedSleep(now - lastTickMs, interval)
      lastTickMs = now
      if (slept && root.lockRequested && root.fingerprintPaused) {
        stop()
        root.fingerprintSleptWhilePaused = true
        root.resumeFingerprint()
        root.armBlankTimer(idleBlankTimer.resumeMs)
      } else if (slept || !root.fingerprintPaused || --ticksLeft <= 0) {
        stop()
      }
    }
  }

  Timer {
    id: fingerprintReachTimer
    interval: FingerprintModel.REACH_TIMEOUT_MS
    repeat: false
    onTriggered: root.timeoutFingerprintReach()
  }

  Process {
    id: readlinkProc
    command: ["bash", "-c", "path=$(readlink -f -- \"$1\") && printf '%s\\n%s\\n' \"$path\" \"$(stat -Lc %Y:%s -- \"$path\" 2>/dev/null)\"", "_", root.currentBackgroundLink]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = String(text || "").split("\n")
        var next = String(lines[0] || "").trim()
        var signature = String(lines[1] || "").trim()
        if (next !== root.backgroundPath) {
          root.videoPosterPath = ""
          root.backgroundPath = next
          root.backgroundSignature = signature
          root.backgroundVersion += 1
        } else if (signature !== root.backgroundSignature) {
          root.backgroundSignature = signature
          root.backgroundVersion += 1
        }
        root.refreshPoster()
      }
    }
  }

  Process {
    id: posterProc
    property string sourcePath: ""
    command: ["bash", Quickshell.env("OMARCHY_PATH") + "/shell/plugins/lock/poster.sh", sourcePath]
    stdout: StdioCollector { id: posterOutput; waitForEnd: true }
    onExited: function(exitCode) {
      if (sourcePath !== root.backgroundPath) {
        root.refreshPoster()
      } else {
        root.videoPosterPath = exitCode === 0 ? String(posterOutput.text || "").trim() : ""
      }
    }
  }

  Process {
    id: fingerprintCheckProc
    command: ["bash", "-c", "if [[ -f /etc/pam.d/omarchy-lock-fingerprint ]] && command -v fprintd-list >/dev/null 2>&1; then LC_ALL=C fprintd-list \"$USER\" 2>&1; else echo no; fi"]
    stdout: StdioCollector { id: fingerprintCheckStdout; waitForEnd: true }
    onExited: root.applyFingerprintProbe(fingerprintCheckStdout.text)
  }

  Process {
    id: pinCheckProc
    command: ["bash", "-c", "if [[ -r \"$HOME/.pinlock/$USER.pin\" ]]; then echo yes; else echo no; fi"]
    stdout: StdioCollector { id: pinCheckStdout; waitForEnd: true }
    onExited: {
      root.pinEnrolled = String(pinCheckStdout.text || "").trim() === "yes"
      root.syncAuthModeWithAvailability()
    }
  }

  Process {
    id: bootLockCheckProc
    command: ["bash", "-c", "dir=\"${XDG_RUNTIME_DIR:-/tmp/omarchy-pin-$EUID}\"; [[ -d $dir && -O $dir && ! -L $dir ]] || exit 1; [[ -f \"$dir/omarchy-pin-boot-locked\" ]]"]
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.bootLockCompleted = true
        root.bootLockPending = false
        bootLockRetryTimer.stop()
        return
      }
      if (exitCode === 1) {
        root.bootLockPending = true
        root.attemptBootLock()
        return
      }
      if (!bootLockRetryTimer.running) bootLockRetryTimer.start()
    }
  }

  Process {
    id: bootLockMarkProc
    command: ["bash", "-c", "dir=\"${XDG_RUNTIME_DIR:-/tmp/omarchy-pin-$EUID}\"; mkdir -m 700 -p \"$dir\" && [[ -d $dir && -O $dir && ! -L $dir ]] && : > \"$dir/omarchy-pin-boot-locked\""]
    onExited: function(exitCode) {
      if (exitCode === 0 && sessionLock.secure) {
        root.bootLockCompleted = true
        root.bootLockPending = false
        bootLockRetryTimer.stop()
        root.logEvent("lock-on-boot-confirmed")
      } else if (!bootLockRetryTimer.running) {
        bootLockRetryTimer.start()
      }
    }
  }

  Timer {
    id: unlockAnimationTimer
    interval: 220
    repeat: false
    onTriggered: root.finishUnlock()
  }

  Timer {
    id: sleepHideResetTimer
    interval: 15000
    repeat: false
    onTriggered: {
      if (root.preparingForSleep) {
        root.preparingForSleep = false
        root.logEvent("sleep-prepare-timeout")
      }
    }
  }

  Process {
    id: sleepMonitorProc
    running: true
    command: ["dbus-monitor", "--system", "type='signal',interface='org.freedesktop.login1.Manager',member='PrepareForSleep'"]
    stdout: SplitParser {
      onRead: function(line) {
        var trimmed = String(line || "").trim()
        if (trimmed === "boolean true") {
          root.preparingForSleep = true
          root.sleepPreparedAtMs = Date.now()
          sleepHideResetTimer.restart()
          root.logEvent("sleep-prepare")
        } else if (trimmed === "boolean false") {
          root.preparingForSleep = false
          sleepHideResetTimer.stop()
          root.logEvent("sleep-wake")
        }
      }
    }
  }

  Timer {
    id: bootLockRetryTimer
    interval: 1000
    repeat: true
    onTriggered: {
      if (!root.pinLockOnBoot || root.bootLockCompleted) {
        stop()
        return
      }
      if (root.bootLockPending) {
        root.attemptBootLock()
      } else {
        root.maybeLockOnBoot()
      }
    }
  }

  Timer {
    id: fingerprintRecheckTimer
    interval: FingerprintModel.ERROR_RETRY_BASE_MS
    repeat: false
    onTriggered: root.refreshFingerprintStatus()
  }

  Process {
    id: strandedLockCheckProc
    command: ["bash", "-c", "omarchy-hyprland-session-lock-stranded \"$PPID\""]
    onExited: function(exitCode) {
      if (exitCode === 2) return

      root.strandedLockResolved = true
      root.strandedLock = exitCode === 0 && !root.currentlyLocked()
      root.recoverStrandedLock()
    }
  }

  Process {
    id: wakeProcess
    command: ["bash", "-c", "omarchy-system-wake"]
  }

  Process {
    id: blankProcess
    command: ["bash", "-c", "omarchy-brightness-keyboard off; omarchy-brightness-display off"]
  }

  Timer {
    id: idleBlankTimer
    readonly property int idleMs: 5000
    readonly property int resumeMs: 15000
    interval: idleMs
    repeat: false
    property double armedAt: 0
    onTriggered: {
      if (Date.now() - armedAt > interval + 2000) {
        root.armBlankTimer(resumeMs)
        return
      }
      if (root.lockRequested && !root.authenticatingPassword && !root.authenticatingPin) root.runBlank()
    }
  }

  Timer {
    id: sessionLockStabilizeTimer
    interval: 500
    repeat: false
    onTriggered: root.requestSessionLock()
  }

  Timer {
    id: pendingSessionLockTimer
    interval: 100
    repeat: true
    onTriggered: root.requestSessionLock()
  }

  Timer {
    id: strandedLockRetryTimer
    interval: 500
    repeat: true
    readonly property int budget: 20
    property int remaining: 20
    running: !root.strandedLockResolved && remaining > 0

    function rearm() {
      if (!root.strandedLockResolved) remaining = budget
    }

    onTriggered: {
      remaining -= 1
      root.checkStrandedLock()
    }
  }

  Connections {
    target: Quickshell
    function onScreensChanged() {
      var screens = root.realScreenCount()
      if (screens > root.knownScreenCount) {
        root.resumeFingerprint()
        if (root.lockRequested) root.armBlankTimer()
      }
      root.knownScreenCount = screens
      root.requestSessionLock()

      strandedLockRetryTimer.rearm()
      root.checkStrandedLock()
    }
  }

  onAuthenticatingPasswordChanged: {
    if (!lockRequested) return
    if (authenticatingPassword) idleBlankTimer.stop()
    else if (!authenticatingPin) armBlankTimer()
  }

  onAuthenticatingPinChanged: {
    if (!lockRequested) return
    if (authenticatingPin) idleBlankTimer.stop()
    else if (!authenticatingPassword) armBlankTimer()
  }

  FileView {
    path: "/etc/pam.d/omarchy-lock-password"
    watchChanges: true
    printErrors: false
    onLoaded: root.passwordPamConfigured = true
    onLoadFailed: root.passwordPamConfigured = false
    onFileChanged: reload()
  }

  FileView {
    path: "/etc/pam.d/omarchy-lock-pin"
    watchChanges: true
    printErrors: false
    onLoaded: {
      root.pinPamConfigured = true
      root.syncAuthModeWithAvailability()
    }
    onLoadFailed: {
      root.pinPamConfigured = false
      root.syncAuthModeWithAvailability()
    }
    onFileChanged: reload()
  }

  FileView {
    id: pinConfigView
    path: root.pinConfigPath
    watchChanges: true
    printErrors: false
    onLoaded: root.applyPinConfig(text())
    onLoadFailed: root.applyPinConfig("")
    onFileChanged: reload()
  }

  onPasswordPamConfiguredChanged: {
    if (!passwordPamConfigured) return

    strandedLock = false
    strandedLockResolved = false
    strandedLockRetryTimer.rearm()
    checkStrandedLock()
    maybeLockOnBoot()
  }

  Component.onCompleted: {
    knownScreenCount = realScreenCount()
    refreshBackground()
    refreshFingerprintStatus()
    refreshPinStatus()
    checkStrandedLock()
  }

  ShellIpc {
    target: "lock"

    function lock(): string {
      if (!root.passwordPamConfigured) return "missing-pam"
      if (root.currentlyLocked()) root.noteSleepRequested()
      if (!root.currentlyLocked() && !root.beginLock()) return "failed"
      return "ok"
    }

    function isLocked(): string {
      return root.currentlyLocked() ? "true" : "false"
    }

    function status(): string {
      return JSON.stringify({
        locked: root.currentlyLocked(),
        requested: root.lockRequested,
        pending: root.pendingSessionLock,
        sessionLocked: sessionLock.locked,
        secure: sessionLock.secure,
        realScreens: root.realScreenCount(),
        passwordPam: root.passwordPamConfigured,
        pinPam: root.pinPamConfigured,
        pinEnrolled: root.pinEnrolled,
        pinAvailable: root.pinAvailable,
        pinLength: root.pinLength,
        pinAutoSubmit: root.pinAutoSubmit,
        lockOnBoot: root.pinLockOnBoot,
        authMode: root.authMode,
        fingerprint: root.fingerprintConfigured,
        fingerprintUnavailable: root.fingerprintUnavailable,
        authenticating: root.authenticating,
        lastEvent: root.lastEvent,
        lastEventAt: root.lastEventAt
      })
    }

    function refresh(): string {
      root.refreshPinStatus()
      root.refreshFingerprintStatus()
      return "ok"
    }

    function preview(): string {
      root.refreshBackground()
      root.refreshFingerprintStatus()
      root.refreshPinStatus()
      root.previewAuthMode = root.pinPamConfigured ? "pin" : "password"
      root.previewVisible = true
      return "ok"
    }

    function hidePreview(): string {
      root.previewVisible = false
      return "ok"
    }
  }
}
