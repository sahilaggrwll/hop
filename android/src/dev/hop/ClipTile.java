package dev.hop;

import android.app.PendingIntent;
import android.content.Intent;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

/** The Quick Settings button that copies the phone's clipboard to the Mac. */
public final class ClipTile extends TileService {
    @Override public void onStartListening() {
        Tile tile = getQsTile();
        if (tile == null) return;
        Hub hub = Hub.get(this);
        tile.setState(Tile.STATE_INACTIVE); // a button, not a switch
        tile.setSubtitle(hub.isConnected() ? hub.macName() : "Not connected");
        tile.updateTile();
    }

    @Override public void onClick() {
        // Android only lets an app read the clipboard while it is on screen, so open one briefly.
        Intent intent = new Intent(this, SendActivity.class)
                .setAction(SendActivity.CLIPBOARD).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        startActivityAndCollapse(PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE));
    }
}
