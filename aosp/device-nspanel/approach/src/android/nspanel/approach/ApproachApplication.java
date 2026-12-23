// SPDX-License-Identifier: Apache-2.0

package android.nspanel.approach;

import android.app.Application;
import android.app.NotificationManager;
import android.content.BroadcastReceiver;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.database.ContentObserver;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.os.BatteryManager;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.os.SystemProperties;
import android.provider.Settings;
import android.util.Log;

/**
 * The screen of the panel: on when someone stands in front of it, and off at
 * night. Settings, Display, Screen on approach turns either off, and sets the
 * proximity sensor's sensitivity (ApproachSettingsActivity, ApproachSettings).
 *
 * <p>Approach: while the proximity sensor (the sensors HAL's, by thresholds
 * for a person in front) says near, this counts as user activity, every
 * {@link #REPEAT_MS}. That brightens a dimmed screen and keeps it bright while
 * they stay, and turns on a screen that is off. The HAL reads the sensitivity
 * from a property that this app sets.
 *
 * <p>Night: while a mode silences notifications (Settings, Modes: one such as
 * Sleeping on its schedule, or Do Not Disturb by hand), "stay awake while
 * charging" is off, so the screen turns off at its timeout instead of
 * dimming. Someone in front of the panel or a touch (the touchscreen's .idc)
 * turns it on again. When the mode ends, the screen comes on, and dims at its
 * timeout as by day.
 */
public class ApproachApplication extends Application implements SensorEventListener {
    private static final String TAG = "NSPanelApproach";

    // Within the shortest screen timeout Settings offers (15 s).
    private static final long REPEAT_MS = 10_000;

    // "Stay awake while charging" by day: on mains power, which is all the
    // panel has (health/), as def_stay_on_while_plugged_in sets it for a new
    // /data.
    private static final int STAY_ON = BatteryManager.BATTERY_PLUGGED_AC;

    private final Handler mHandler = new Handler(Looper.getMainLooper());
    private PowerManager mPowerManager;
    private NotificationManager mNotificationManager;
    private SensorManager mSensorManager;
    private Sensor mProximity;
    // Whether the proximity sensor is in use, for the approach.
    private boolean mListening;
    // Whether it is night, null until known.
    private Boolean mNight;

    private final Runnable mUserActivity = new Runnable() {
        @Override
        public void run() {
            wake();
            mHandler.postDelayed(this, REPEAT_MS);
        }
    };

    private final BroadcastReceiver mInterruptionFilterChanged = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            updateNight();
        }
    };

    private final ContentObserver mSettingsChanged = new ContentObserver(mHandler) {
        @Override
        public void onChange(boolean selfChange) {
            updateSettings();
        }
    };

    @Override
    public void onCreate() {
        super.onCreate();
        mPowerManager = getSystemService(PowerManager.class);
        mNotificationManager = getSystemService(NotificationManager.class);
        mSensorManager = getSystemService(SensorManager.class);
        mProximity = mSensorManager.getDefaultSensor(Sensor.TYPE_PROXIMITY);

        if (mProximity == null) {
            Log.e(TAG, "No proximity sensor");
        }

        ContentResolver resolver = getContentResolver();

        for (String key : ApproachSettings.KEYS) {
            resolver.registerContentObserver(Settings.Global.getUriFor(key), false,
                    mSettingsChanged);
        }

        registerReceiver(mInterruptionFilterChanged,
                new IntentFilter(NotificationManager.ACTION_INTERRUPTION_FILTER_CHANGED),
                Context.RECEIVER_NOT_EXPORTED);
        updateSettings();
    }

    @Override
    public void onSensorChanged(SensorEvent event) {
        boolean near = event.values[0] < event.sensor.getMaximumRange();
        mHandler.removeCallbacks(mUserActivity);
        if (near) {
            mUserActivity.run();
        }
    }

    @Override
    public void onAccuracyChanged(Sensor sensor, int accuracy) {
    }

    /** Follows the settings: the approach on or off, its sensitivity, and the night. */
    private void updateSettings() {
        boolean approach = ApproachSettings.isApproachOn(this) && mProximity != null;
        String sensitivity = ApproachSettings.getSensitivity(this);

        // The proximity sensor only while the approach is on, so the HAL stops measuring.
        if (approach && !mListening) {
            mSensorManager.registerListener(this, mProximity, SensorManager.SENSOR_DELAY_NORMAL,
                    mHandler);
        } else if (!approach && mListening) {
            mSensorManager.unregisterListener(this);
            mHandler.removeCallbacks(mUserActivity);
        }

        mListening = approach;

        // The HAL applies a new sensitivity from its next reading.
        try {
            SystemProperties.set(ApproachSettings.SENSITIVITY_PROPERTY, sensitivity);
        } catch (RuntimeException e) {
            Log.e(TAG, "Cannot set " + ApproachSettings.SENSITIVITY_PROPERTY, e);
        }

        Log.i(TAG, "Approach " + (approach ? "on" : "off") + ", sensitivity " + sensitivity
                + ", night mode " + (ApproachSettings.isNightModeOn(this) ? "on" : "off"));
        updateNight();
    }

    /** User activity: turns on the screen if it is off, and brightens it. */
    private void wake() {
        long now = SystemClock.uptimeMillis();
        if (!mPowerManager.isInteractive()) {
            mPowerManager.wakeUp(now, PowerManager.WAKE_REASON_APPLICATION, TAG);
        }
        mPowerManager.userActivity(now, PowerManager.USER_ACTIVITY_EVENT_OTHER, 0);
    }

    /**
     * Night or day by the modes, unless the night mode is off; the screen comes on when night
     * ends.
     */
    private void updateNight() {
        int filter = mNotificationManager.getCurrentInterruptionFilter();
        boolean night = ApproachSettings.isNightModeOn(this)
                && filter != NotificationManager.INTERRUPTION_FILTER_ALL
                && filter != NotificationManager.INTERRUPTION_FILTER_UNKNOWN;
        if (mNight != null && mNight == night) {
            return;
        }
        boolean morning = mNight != null && !night;
        mNight = night;
        Settings.Global.putInt(getContentResolver(), Settings.Global.STAY_ON_WHILE_PLUGGED_IN,
                night ? 0 : STAY_ON);
        Log.i(TAG, night ? "Night: the screen turns off at its timeout"
                : "Day: the screen dims at its timeout");
        if (morning) {
            wake();
        }
    }
}
