// SPDX-License-Identifier: Apache-2.0

package android.nspanel.approach;

import android.app.Application;
import android.app.NotificationManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.os.BatteryManager;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.provider.Settings;
import android.util.Log;

/**
 * The screen of the panel: on when someone stands in front of it, and off at
 * night.
 *
 * <p>Approach: while the proximity sensor (the sensors HAL's, by thresholds
 * for a person in front) says near, this counts as user activity, every
 * {@link #REPEAT_MS}. That brightens a dimmed screen and keeps it bright while
 * they stay, and turns on a screen that is off.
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

    @Override
    public void onCreate() {
        super.onCreate();
        mPowerManager = getSystemService(PowerManager.class);
        mNotificationManager = getSystemService(NotificationManager.class);
        registerReceiver(mInterruptionFilterChanged,
                new IntentFilter(NotificationManager.ACTION_INTERRUPTION_FILTER_CHANGED),
                Context.RECEIVER_NOT_EXPORTED);
        updateNight();

        SensorManager sensorManager = getSystemService(SensorManager.class);
        Sensor proximity = sensorManager.getDefaultSensor(Sensor.TYPE_PROXIMITY);
        if (proximity == null) {
            Log.e(TAG, "No proximity sensor");
            return;
        }
        sensorManager.registerListener(this, proximity, SensorManager.SENSOR_DELAY_NORMAL,
                mHandler);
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

    /** User activity: turns on the screen if it is off, and brightens it. */
    private void wake() {
        long now = SystemClock.uptimeMillis();
        if (!mPowerManager.isInteractive()) {
            mPowerManager.wakeUp(now, PowerManager.WAKE_REASON_APPLICATION, TAG);
        }
        mPowerManager.userActivity(now, PowerManager.USER_ACTIVITY_EVENT_OTHER, 0);
    }

    /** Night or day by the modes; the screen comes on when night ends. */
    private void updateNight() {
        int filter = mNotificationManager.getCurrentInterruptionFilter();
        boolean night = filter != NotificationManager.INTERRUPTION_FILTER_ALL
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
