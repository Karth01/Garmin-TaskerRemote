import Toybox.Communications;
import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;
import Toybox.Attention;

// Shared utility class for common task operations
class TaskerUtils {

    // Tuneable timing constants
    static const MIN_TRIGGER_INTERVAL_MS = 800;  // Prevents rapid openWebPage() bursts flooding GCM
    static const AUTO_EXIT_DELAY_MS = 1600;      // Matches Tasker Trigger's handoff window before exit

    // Cached task data to avoid repeated property lookups (expanded to 19 tasks)
    static var _cachedTasks as Array<String>?;
    static var _cacheInitialized as Boolean = false;

    // Cached settings to avoid repeated property lookups
    static var _cachedDisableVibration as Boolean = false;
    static var _cachedUseNewBackButtonBehavior as Boolean = false;
    static var _cachedDisableSinglePress as Boolean = false;
    static var _cachedSwitchOnSelect as Boolean = false;
    static var _settingsCacheInitialized as Boolean = false;

    // Rate-limit timestamp (ms since boot)
    static var _lastTriggerMs as Lang.Number = 0;

    // Global managers that persist across view transitions
    static var _globalBackButtonManager as BackButtonManager?;
    static var _delayedExitHelper as DelayedExitHelper?;

    // Initialize task cache to reduce property lookups
    static function initializeTaskCache() as Void {
        if (_cacheInitialized) {
            return;
        }

        _cachedTasks = new Array<String>[20]; // Index 0 unused, 1-19 align with task numbers
        _cachedTasks[0] = ""; // Unused slot to align indices with task numbers
        for (var i = 1; i <= 19; i++) {
            var taskKey = "task_" + i.toString();
            var taskName = Application.Properties.getValue(taskKey);
            if (taskName != null) {
                taskName = (Application.getApp() as TaskerRemoteApp).trimString(taskName);
            }
            _cachedTasks[i] = (taskName != null && taskName.length() > 0) ? taskName : "";
        }
        _cacheInitialized = true;
    }

    // Refresh cache when settings change
    static function refreshTaskCache() as Void {
        _cacheInitialized = false;
        _settingsCacheInitialized = false; // Also refresh settings cache
        initializeTaskCache();
    }

    // Initialize settings cache to reduce property lookups
    static function initializeSettingsCache() as Void {
        if (_settingsCacheInitialized) {
            return;
        }

        var disableVibration = Application.Properties.getValue("disable_vibration");
        var useNewBehavior = Application.Properties.getValue("useNewBackButtonBehavior");
        var disableSinglePress = Application.Properties.getValue("disable_single_press");
        var switchOnSelect = Application.Properties.getValue("switch_on_select");

        _cachedDisableVibration = (disableVibration == true); // Default to false
        _cachedUseNewBackButtonBehavior = (useNewBehavior == true); // Default to false
        _cachedDisableSinglePress = (disableSinglePress == true); // Default to false
        _cachedSwitchOnSelect = (switchOnSelect == true); // Default to false
        _settingsCacheInitialized = true;
    }

    // Getter functions for cached settings to avoid direct property access
    static function getDisableVibration() as Boolean {
        initializeSettingsCache();
        return _cachedDisableVibration;
    }

    static function getUseNewBackButtonBehavior() as Boolean {
        initializeSettingsCache();
        return _cachedUseNewBackButtonBehavior;
    }

    static function getDisableSinglePress() as Boolean {
        initializeSettingsCache();
        return _cachedDisableSinglePress;
    }

    static function getSwitchOnSelect() as Boolean {
        initializeSettingsCache();
        return _cachedSwitchOnSelect;
    }

    // Helper function to execute a task request and provide feedback.
    // Returns true if dispatched, false if disconnected or rate-limited.
    static function executeTaskRequest(taskName as String) as Lang.Boolean {
        // 1. Verify active phone connection before sending
        var deviceSettings = System.getDeviceSettings();
        if (!deviceSettings.phoneConnected) {
            // Distinct double-short buzz to signal "Phone not connected"
            if (!getDisableVibration() && Attention has :vibrate) {
                var errVibe = [
                    new Attention.VibeProfile(80, 80),
                    new Attention.VibeProfile(0, 80),
                    new Attention.VibeProfile(80, 80)
                ];
                Attention.vibrate(errVibe);
            }
            return false;
        }

        // 2. Debounce rapid consecutive requests to avoid flooding GCM
        var now = System.getTimer();
        var elapsed = now - _lastTriggerMs;
        if (_lastTriggerMs != 0 && elapsed >= 0 && elapsed < MIN_TRIGGER_INTERVAL_MS) {
            return false;
        }
        _lastTriggerMs = now;

        // 3. Dispatch openWebPage request to Garmin Connect Mobile
        var url = "http://" + taskName;
        Communications.openWebPage(url, {}, {});

        // Provide single confirmation vibration (unless disabled)
        if (!getDisableVibration() && Attention has :vibrate) {
            var vibeData = [new Attention.VibeProfile(50, 200)]; // 50% intensity, 200ms pulse
            Attention.vibrate(vibeData);
        }
        return true;
    }

    // Trigger a task by its index (1-19)
    // Returns true if task was triggered successfully, false otherwise
    static function triggerTask(taskIndex as Lang.Number) as Lang.Boolean {
        return triggerTaskWithExit(taskIndex, false);
    }

    // Trigger a task by its index (1-19) with optional delayed auto-exit
    // Returns true if task was triggered successfully, false otherwise
    static function triggerTaskWithExit(taskIndex as Lang.Number, shouldExit as Lang.Boolean) as Lang.Boolean {
        initializeTaskCache();

        if (taskIndex < 1 || taskIndex > 19 || _cachedTasks == null) {
            return false;
        }

        var taskName = _cachedTasks[taskIndex];
        if (taskName.length() > 0) {
            var sent = executeTaskRequest(taskName);

            // Delay exit so the watch firmware finishes handing off openWebPage()
            if (sent && shouldExit) {
                getDelayedExitHelper().schedule(AUTO_EXIT_DELAY_MS);
            }

            return sent;
        }
        return false;
    }

    // Find and trigger the first available configured task (for glance view)
    // Returns true if a task was found and triggered, false otherwise
    static function triggerFirstAvailableTask() as Lang.Boolean {
        initializeTaskCache();

        if (_cachedTasks == null) {
            return false;
        }

        // Find the first configured task using cached data
        for (var i = 1; i <= 19; i++) {
            var taskName = _cachedTasks[i];
            if (taskName.length() > 0) {
                return executeTaskRequest(taskName);
            }
        }
        return false;
    }

    // Check if a task is configured (has non-empty value)
    static function isTaskConfigured(taskIndex as Lang.Number) as Lang.Boolean {
        if (taskIndex < 1 || taskIndex > 19) {
            return false;
        }

        initializeTaskCache();

        if (_cachedTasks == null) {
            return false;
        }

        return _cachedTasks[taskIndex].length() > 0;
    }

    // Get cached task name directly (for menu optimization)
    static function getCachedTaskName(taskIndex as Lang.Number) as String {
        if (taskIndex < 1 || taskIndex > 19) {
            return "";
        }

        initializeTaskCache();

        if (_cachedTasks == null) {
            return "";
        }

        return _cachedTasks[taskIndex];
    }

    // Check if a task index is an auto-exit task (11-15)
    static function isAutoExitTask(taskIndex as Lang.Number) as Lang.Boolean {
        return taskIndex >= 11 && taskIndex <= 15;
    }

    // Centralized exit function to ensure consistent behavior
    static function performExit() as Void {
        if (_delayedExitHelper != null) {
            _delayedExitHelper.cancel();
        }
        var manager = getGlobalBackButtonManager();
        if (manager != null) {
            manager.cleanup();
        }
        System.exit();
    }

    // Back button timer management - global instance that persists across views
    static function getGlobalBackButtonManager() as BackButtonManager {
        if (_globalBackButtonManager == null) {
            _globalBackButtonManager = new BackButtonManager();
        }
        return _globalBackButtonManager;
    }

    // Delayed exit timer helper instance (avoids static Method callback issues)
    static function getDelayedExitHelper() as DelayedExitHelper {
        if (_delayedExitHelper == null) {
            _delayedExitHelper = new DelayedExitHelper();
        }
        return _delayedExitHelper;
    }
}

// Instance-based timer helper for delayed auto-exit
class DelayedExitHelper {
    var _timer as Timer.Timer?;

    function initialize() {
        _timer = null;
    }

    function schedule(delayMs as Lang.Number) as Void {
        cancel();
        _timer = new Timer.Timer();
        _timer.start(method(:onExitTimerExpired), delayMs, false);
    }

    function cancel() as Void {
        if (_timer != null) {
            _timer.stop();
            _timer = null;
        }
    }

    function onExitTimerExpired() as Void {
        _timer = null;
        TaskerUtils.performExit();
    }
}

// Global back button manager that persists across view transitions
class BackButtonManager {
    var _backPressCount as Lang.Number = 0;
    var _backTimer as Timer.Timer?;
    var _doublePressCallback as Method?;
    var _triplePressCallback as Method?;
    var _singlePressCallback as Method?;

    function initialize() {
        _backTimer = null;
        _backPressCount = 0;
        _doublePressCallback = null;
        _triplePressCallback = null;
        _singlePressCallback = null;
    }

    // Handle back button press with single, double, and triple press callbacks
    function handleBackPress(singlePressCallback as Method, doublePressCallback as Method, triplePressCallback as Method) as Void {
        _backPressCount++;

        if (_backPressCount == 1) {
            // First press: store callbacks and start a timer
            _singlePressCallback = singlePressCallback;
            _doublePressCallback = doublePressCallback;
            _triplePressCallback = triplePressCallback;
            _backTimer = new Timer.Timer();
            _backTimer.start(method(:onBackTimerExpired), 500, false);
        } else if (_backPressCount == 2) {
            // Second press: do nothing, just wait for the timer
        } else if (_backPressCount >= 3) {
            // Third press: invoke triple press callback immediately and clean up
            cleanup();
            triplePressCallback.invoke();
        }
    }

    // Legacy handler for original back button behavior (immediate single press)
    function handleBackPressLegacy(singlePressCallback as Method, doublePressCallback as Method) as Void {
        _backPressCount++;

        if (_backPressCount == 1) {
            // First press: invoke single press action immediately and start a timer
            singlePressCallback.invoke();
            _doublePressCallback = doublePressCallback;
            _backTimer = new Timer.Timer();
            _backTimer.start(method(:onBackTimerExpiredLegacy), 500, false);
        } else if (_backPressCount >= 2) {
            // Second press: invoke double press action and clean up
            cleanup();
            doublePressCallback.invoke();
        }
    }

    // Timer callback for new behavior - executes the correct action based on press count
    function onBackTimerExpired() as Void {
        var cb = null;
        if (_backPressCount == 1) {
            cb = _singlePressCallback;
        } else if (_backPressCount == 2) {
            cb = _doublePressCallback;
        }

        cleanup();

        if (cb != null) {
            cb.invoke();
        }
    }

    // Timer callback for legacy behavior
    function onBackTimerExpiredLegacy() as Void {
        // In the legacy implementation, the single press has already fired.
        // This timer expiring simply means a double press did not occur.
        cleanup();
    }

    // Check if we're currently in double press detection window
    function isInDoublePressWindow() as Lang.Boolean {
        return _backTimer != null && _backPressCount > 0;
    }

    // Clean up timer resources
    function cleanup() as Void {
        if (_backTimer != null) {
            _backTimer.stop();
            _backTimer = null;
        }
        _backPressCount = 0;
        _singlePressCallback = null;
        _doublePressCallback = null;
        _triplePressCallback = null;
    }
}