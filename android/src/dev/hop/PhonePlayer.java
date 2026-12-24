package dev.hop;

import android.content.ComponentName;
import android.graphics.Bitmap;
import android.graphics.drawable.BitmapDrawable;
import android.media.AudioManager;
import android.media.MediaMetadata;
import android.media.session.MediaController;
import android.media.session.MediaSessionManager;
import android.media.session.PlaybackState;
import java.util.List;

/** Watches whatever is playing on the phone, so the Mac can show and control it. */
final class PhonePlayer extends MediaController.Callback
        implements MediaSessionManager.OnActiveSessionsChangedListener {
    private final Hub hub;
    private final MediaSessionManager sessions;
    private final ComponentName listener;
    private MediaController player;
    private String last = "";

    PhonePlayer(LinkService service, Hub hub) {
        this.hub = hub;
        sessions = service.getSystemService(MediaSessionManager.class);
        listener = new ComponentName(service, LinkService.class);
        sessions.addOnActiveSessionsChangedListener(this, listener, hub.main);
        onActiveSessionsChanged(sessions.getActiveSessions(listener));
    }

    void close() {
        sessions.removeOnActiveSessionsChangedListener(this);
        if (player != null) player.unregisterCallback(this);
    }

    @Override public void onActiveSessionsChanged(List<MediaController> controllers) {
        MediaController best = null;
        for (MediaController controller : controllers) {
            // Our own session shows the Mac's music. Sending it back would go in circles.
            if (controller.getPackageName().equals(hub.app.getPackageName())) continue;
            if (best == null || (isPlaying(controller) && !isPlaying(best))) best = controller;
        }
        if (player != null) player.unregisterCallback(this);
        player = best;
        if (player != null) player.registerCallback(this, hub.main);
        sendIfNew();
    }

    @Override public void onPlaybackStateChanged(PlaybackState state) { sendIfNew(); }
    @Override public void onMetadataChanged(MediaMetadata metadata) { sendIfNew(); }
    @Override public void onSessionDestroyed() { onActiveSessionsChanged(sessions.getActiveSessions(listener)); }

    void send() {
        last = "";
        sendIfNew();
    }

    private void sendIfNew() {
        String title = "", artist = "";
        MediaMetadata data = player == null ? null : player.getMetadata();
        if (data != null) {
            title = text(data, MediaMetadata.METADATA_KEY_TITLE, MediaMetadata.METADATA_KEY_DISPLAY_TITLE);
            artist = text(data, MediaMetadata.METADATA_KEY_ARTIST, MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE);
        }
        boolean playing = isPlaying(player);
        Bitmap art = data == null ? null : art(data);
        String now = title + "\n" + artist + "\n" + playing + (art == null ? "" : art.getGenerationId());
        if (now.equals(last)) return;
        String picture = art == null ? ""
                : Hub.encode(new BitmapDrawable(hub.app.getResources(), art), 160, Bitmap.CompressFormat.JPEG);
        // Remember it only if it went out, so it is sent again after reconnecting.
        if (hub.send(Hub.message("media", "title", title, "artist", artist, "playing", playing, "art", picture))) last = now;
    }

    void perform(String command) {
        if (player == null) return;
        MediaController.TransportControls controls = player.getTransportControls();
        switch (command) {
            case "play" -> { if (isPlaying(player)) controls.pause(); else controls.play(); }
            case "next" -> controls.skipToNext();
            case "prev" -> controls.skipToPrevious();
            case "louder" -> player.adjustVolume(AudioManager.ADJUST_RAISE, 0);
            case "quieter" -> player.adjustVolume(AudioManager.ADJUST_LOWER, 0);
            default -> { }
        }
    }

    private static Bitmap art(MediaMetadata data) {
        Bitmap art = data.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART);
        return art != null ? art : data.getBitmap(MediaMetadata.METADATA_KEY_ART);
    }

    private static boolean isPlaying(MediaController controller) {
        PlaybackState state = controller == null ? null : controller.getPlaybackState();
        return state != null && state.isActive();
    }

    private static String text(MediaMetadata data, String key, String fallback) {
        CharSequence value = data.getText(key);
        if (value == null || value.length() == 0) value = data.getText(fallback);
        return value == null ? "" : value.toString();
    }
}
