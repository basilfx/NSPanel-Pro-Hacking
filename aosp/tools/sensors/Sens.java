import android.content.Context;
import android.content.ContextWrapper;
import android.content.pm.ApplicationInfo;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;

/**
 * Sens <seconds>: lists the sensors and prints the events of the default
 * light and proximity sensor for that long, through the framework's
 * SensorManager, as the shell (app_process; see docs/features.md).
 */
public class Sens {
    public static void main(String[] args) throws Exception {
        int seconds = Integer.parseInt(args[0]);
        Looper.prepareMainLooper();
        Context context = new ContextWrapper(null) {
            @Override
            public ApplicationInfo getApplicationInfo() {
                ApplicationInfo info = new ApplicationInfo();
                info.packageName = "com.android.shell";
                info.targetSdkVersion = 36;
                return info;
            }

            @Override
            public String getPackageName() {
                return "com.android.shell";
            }

            @Override
            public String getOpPackageName() {
                return "com.android.shell";
            }

            @Override
            public String getAttributionTag() {
                return null;
            }

            @Override
            public int getDeviceId() {
                return 0;
            }

            @Override
            public Looper getMainLooper() {
                return Looper.getMainLooper();
            }
        };
        SensorManager manager = (SensorManager) Class
                .forName("android.hardware.SystemSensorManager")
                .getConstructor(Context.class, Looper.class)
                .newInstance(context, Looper.getMainLooper());
        for (Sensor s : manager.getSensorList(Sensor.TYPE_ALL)) {
            System.out.println("sensor: " + s);
        }
        final long start = SystemClock.elapsedRealtime();
        SensorEventListener listener = new SensorEventListener() {
            @Override
            public void onSensorChanged(SensorEvent event) {
                System.out.printf("%6.2f s %s %.1f%n",
                        (SystemClock.elapsedRealtime() - start) / 1000.0,
                        event.sensor.getType() == Sensor.TYPE_LIGHT ? "light" : "proximity",
                        event.values[0]);
            }

            @Override
            public void onAccuracyChanged(Sensor sensor, int accuracy) {}
        };
        for (int type : new int[] {Sensor.TYPE_LIGHT, Sensor.TYPE_PROXIMITY}) {
            Sensor sensor = manager.getDefaultSensor(type);
            System.out.println("default " + type + ": " + sensor);
            if (sensor != null) {
                manager.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_NORMAL);
            }
        }
        new Handler(Looper.getMainLooper()).postDelayed(() -> {
            manager.unregisterListener(listener);
            System.exit(0);
        }, seconds * 1000L);
        Looper.loop();
    }
}
