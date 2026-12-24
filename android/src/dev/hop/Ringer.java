package dev.hop;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.Ringtone;
import android.media.RingtoneManager;
import android.os.VibrationAttributes;
import android.os.VibrationEffect;
import android.os.Vibrator;

/** Find my phone: rings at full alarm volume even on silent, for a minute at most. */
final class Ringer {
    private static final int ID = 2;
    private static final String CHANNEL = "find";
    /** The alarm volume from before, kept on disk in case the app or phone dies while ringing. */
    private static final String VOLUME = "alarm_volume";

    private final Hub hub;
    private final SharedPreferences saved;
    private final AudioManager audio;
    private final NotificationManager notifications;
    private final Runnable timeout = this::stop;
    private Ringtone ringtone;

    Ringer(Hub hub) {
        this.hub = hub;
        saved = hub.app.getSharedPreferences("ringer", Context.MODE_PRIVATE);
        audio = hub.app.getSystemService(AudioManager.class);
        restoreVolume();
        notifications = hub.app.getSystemService(NotificationManager.class);
        NotificationChannel channel =
                new NotificationChannel(CHANNEL, "Find my phone", NotificationManager.IMPORTANCE_HIGH);
        channel.setSound(null, null); // we make our own noise
        notifications.createNotificationChannel(channel);
    }

    boolean isRinging() { return ringtone != null; }

    void start() {
        if (isRinging()) return;
        Ringtone sound = RingtoneManager.getRingtone(hub.app,
                RingtoneManager.getActualDefaultRingtoneUri(hub.app, RingtoneManager.TYPE_RINGTONE));
        if (sound == null) {
            sound = RingtoneManager.getRingtone(hub.app, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM));
        }
        if (sound == null) return;
        saved.edit().putInt(VOLUME, audio.getStreamVolume(AudioManager.STREAM_ALARM)).commit();
        audio.setStreamVolume(AudioManager.STREAM_ALARM, audio.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0);
        sound.setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build());
        sound.setLooping(true);
        sound.play();
        ringtone = sound;
        hub.app.getSystemService(Vibrator.class).vibrate(
                VibrationEffect.createWaveform(new long[] {0, 600, 400}, 0),
                VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM));

        PendingIntent stop = PendingIntent.getBroadcast(hub.app, 0,
                new Intent(hub.app, StopReceiver.class), PendingIntent.FLAG_IMMUTABLE);
        notifications.notify(ID, new Notification.Builder(hub.app, CHANNEL)
                .setSmallIcon(R.drawable.ic_tile)
                .setContentTitle("Here I am!")
                .setContentText("Tap to stop ringing")
                .setContentIntent(stop)
                .setDeleteIntent(stop)
                .setAutoCancel(true)
                .build());
        hub.main.postDelayed(timeout, 60_000);
        report();
    }

    void stop() {
        if (!isRinging()) return;
        hub.main.removeCallbacks(timeout);
        ringtone.stop();
        ringtone = null;
        restoreVolume();
        hub.app.getSystemService(Vibrator.class).cancel();
        notifications.cancel(ID);
        report();
    }

    private void restoreVolume() {
        if (!saved.contains(VOLUME)) return;
        audio.setStreamVolume(AudioManager.STREAM_ALARM, saved.getInt(VOLUME, 0), 0);
        saved.edit().remove(VOLUME).commit();
    }

    private void report() {
        hub.send(Hub.message("ringing", "on", isRinging()));
        hub.changed();
    }

    public static final class StopReceiver extends BroadcastReceiver {
        @Override public void onReceive(Context context, Intent intent) { Hub.get(context).ringer.stop(); }
    }
}
