package dev.hop;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.MediaMetadata;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Bundle;
import android.util.Base64;
import org.json.JSONObject;

/** Puts whatever the Mac is playing in the phone's media controls, including the lock screen. */
final class MacPlayer {
    private static final int ID = 1;
    private static final String CHANNEL = "mac_music";

    String title = "", artist = "";
    boolean playing;
    Bitmap art;

    private final Hub hub;
    private final NotificationManager notifications;
    private MediaSession session;

    MacPlayer(Hub hub) {
        this.hub = hub;
        notifications = hub.app.getSystemService(NotificationManager.class);
        notifications.createNotificationChannel(
                new NotificationChannel(CHANNEL, "Music on your Mac", NotificationManager.IMPORTANCE_LOW));
    }

    void perform(String command) { hub.send(Hub.message("mac_cmd", "cmd", command)); }

    void clear() {
        title = artist = "";
        playing = false;
        art = null;
        notifications.cancel(ID);
        if (session != null) session.release();
        session = null;
        hub.changed();
    }

    void update(JSONObject track) {
        if (track.optString("title").isEmpty()) {
            clear();
            return;
        }
        title = track.optString("title");
        artist = track.optString("artist");
        playing = track.optBoolean("playing");
        if (track.has("art")) { // left out while the picture stays the same
            byte[] jpeg = Base64.decode(track.optString("art"), Base64.DEFAULT);
            art = jpeg.length == 0 ? null : BitmapFactory.decodeByteArray(jpeg, 0, jpeg.length);
        }
        show(track.optLong("position", -1), track.optLong("duration", -1));
        hub.changed();
    }

    private void show(long position, long duration) {
        PendingIntent open = PendingIntent.getActivity(hub.app, 0,
                new Intent(hub.app, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        if (session == null) {
            session = new MediaSession(hub.app, "Mac");
            session.setCallback(new MediaSession.Callback() {
                @Override public void onPlay() { perform("play"); }
                @Override public void onPause() { perform("play"); }
                @Override public void onSkipToNext() { perform("next"); }
                @Override public void onSkipToPrevious() { perform("prev"); }
                @Override public void onCustomAction(String command, Bundle extras) { perform(command); }
            }, hub.main);
            session.setSessionActivity(open);
            session.setActive(true);
        }
        session.setMetadata(new MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
                .putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, art)
                .putLong(MediaMetadata.METADATA_KEY_DURATION, duration)
                .build());
        session.setPlaybackState(new PlaybackState.Builder()
                .setActions(PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_PLAY_PAUSE
                        | PlaybackState.ACTION_SKIP_TO_NEXT | PlaybackState.ACTION_SKIP_TO_PREVIOUS)
                .setState(playing ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED,
                        position, playing ? 1 : 0)
                .addCustomAction("quieter", "Quieter", R.drawable.ic_volume_down)
                .addCustomAction("louder", "Louder", R.drawable.ic_volume_up)
                .build());
        notifications.notify(ID, new Notification.Builder(hub.app, CHANNEL)
                .setSmallIcon(R.drawable.ic_tile)
                .setContentTitle(title)
                .setContentText(artist)
                .setSubText(hub.macName())
                .setLargeIcon(art)
                .setContentIntent(open)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setOngoing(playing)
                .setStyle(new Notification.MediaStyle().setMediaSession(session.getSessionToken()))
                .build());
    }
}
