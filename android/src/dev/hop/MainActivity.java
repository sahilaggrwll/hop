package dev.hop;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.NotificationManager;
import android.app.StatusBarManager;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.drawable.Icon;
import android.net.InetAddresses;
import android.net.Uri;
import android.os.Bundle;
import android.os.PowerManager;
import android.provider.Settings;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;
import dev.hop.link.Link;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import org.json.JSONException;
import org.json.JSONObject;

/** Setup, pairing, and buttons for the Mac's music. */
public final class MainActivity extends Activity {
    private static final int DEFAULT_PORT = 48620, CALLS = 1;

    private Hub hub;
    private Ui ui;
    private LinearLayout page;
    private Finder finder;
    private List<Object> lookingOn = List.of();
    private final Map<String, Finder.Place> macs = new TreeMap<>();
    private Pairing pairing;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        hub = Hub.get(this);
        ui = new Ui(this);
        page = ui.column(null);
        ScrollView scroll = new ScrollView(this);
        scroll.addView(page);
        scroll.setOnApplyWindowInsetsListener((view, insets) -> {
            android.graphics.Insets bars = insets.getInsets(
                    WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            page.setPadding(bars.left + ui.dp(12), bars.top, bars.right + ui.dp(12), bars.bottom + ui.dp(24));
            return insets;
        });
        setContentView(scroll);
        boolean night = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        int darkIcons = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
        getWindow().getInsetsController().setSystemBarsAppearance(night ? 0 : darkIcons, darkIcons);
    }

    @Override protected void onResume() {
        super.onResume();
        hub.ringer.stop(); // you found it
        hub.onChange = this::draw;
        hub.watch(true);
        draw();
    }

    @Override protected void onPause() {
        hub.onChange = () -> { };
        hub.watch(false);
        stopLooking();
        super.onPause();
    }

    // Screen

    private void draw() {
        page.removeAllViews();
        ui.header(page, "Hop", status());
        boolean ready = drawSetup();
        if (hub.isPaired()) {
            stopLooking();
            drawMac();
        } else if (ready) {
            drawPairing();
        }
    }

    private String status() {
        if (!hub.isPaired()) return "Connect your phone and your Mac";
        if (hub.isConnected()) return "Connected to " + hub.macName();
        return hub.canLook() ? "Looking for " + hub.macName() + "…" : "Waiting for Wi-Fi";
    }

    /** Lists the permissions still missing. Returns true once the essential one is there. */
    private boolean drawSetup() {
        ComponentName service = new ComponentName(this, LinkService.class);
        boolean listening = getSystemService(NotificationManager.class).isNotificationListenerAccessGranted(service);
        boolean background = getSystemService(PowerManager.class).isIgnoringBatteryOptimizations(getPackageName());
        boolean notify = checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED;
        if (listening && background && notify) return true;

        ui.section(page, "Finish setting up");
        LinearLayout card = ui.card(page);
        if (!listening) {
            ui.pill(ui.row(card, R.drawable.ic_bell, Ui.ORANGE, "Notification access",
                    "Shows your notifications on your Mac and keeps you connected", null), "Allow",
                    () -> startActivity(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                            .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, service.flattenToString())));
        }
        if (!background) {
            ui.pill(ui.row(card, R.drawable.ic_battery, Ui.GREEN, "Run in the background",
                    "Stays connected while the screen is off", null), "Allow",
                    () -> startActivity(new Intent(
                            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:" + getPackageName()))));
        }
        if (!notify) {
            ui.pill(ui.row(card, R.drawable.ic_music, Ui.PURPLE, "Media controls",
                    "Puts your Mac's music in the notification panel", null), "Allow",
                    () -> requestPermissions(new String[] {Manifest.permission.POST_NOTIFICATIONS}, 0));
        }
        if (!listening) {
            ui.row(card, 0, ui.accent, "Switch greyed out?", "Tap the switch once first. Then open App info, tap ⋮ and choose Allow restricted settings",
                    () -> startActivity(new Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + getPackageName()))));
        }
        return listening;
    }

    private void drawMac() {
        if (hub.isConnected()) {
            drawPlayer();
            LinearLayout card = ui.card(page);
            ui.row(card, R.drawable.ic_copy, Ui.BLUE, getString(R.string.send), "Sends the text you last copied",
                    () -> hub.sendText(SendActivity.clipboardText(this)));
            ui.row(card, R.drawable.ic_grid, Ui.GREEN, "Add to Quick settings", "Copy to your Mac from anywhere",
                    this::addTile);
            if (!Calls.allowed(this)) {
                ui.pill(ui.row(card, R.drawable.ic_call, Ui.ORANGE, "Phone calls",
                        "See, answer or decline them on your Mac", null), "Allow",
                        () -> requestPermissions(Calls.PERMISSIONS, CALLS));
            }
            ui.note(page, "Text you copy on your Mac arrives here by itself. You can also select text in any app and "
                    + "choose Copy to Mac.");
        }
        ui.row(ui.card(page), 0, ui.red, "Forget this Mac", null, () -> new AlertDialog.Builder(this)
                .setMessage("Forget " + hub.macName() + "? You'll need to pair again to reconnect.")
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Forget", (dialog, which) -> hub.forget())
                .show());
    }

    private void drawPlayer() {
        MacPlayer player = hub.macPlayer;
        boolean known = !player.title.isEmpty();
        LinearLayout card = ui.card(page);
        card.setPadding(ui.dp(12), ui.dp(20), ui.dp(12), ui.dp(12));

        LinearLayout top = new LinearLayout(this);
        top.setGravity(Gravity.CENTER_VERTICAL);
        top.setPadding(ui.dp(12), 0, ui.dp(12), ui.dp(8));
        LinearLayout.LayoutParams art = new LinearLayout.LayoutParams(ui.dp(52), ui.dp(52));
        art.setMarginEnd(ui.dp(16));
        top.addView(player.art == null
                ? ui.badge(R.drawable.ic_music, Ui.PURPLE, 52, 16) : ui.picture(player.art, 16), art);
        LinearLayout words = ui.column(null);
        words.addView(ui.single(ui.label(known ? player.title : "Music on your Mac", 18, ui.text, 600)));
        words.addView(ui.single(ui.label(
                !known ? "Controls whatever is playing" : player.artist.isEmpty() ? hub.macName() : player.artist,
                14, ui.soft, 400)));
        top.addView(words, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
        card.addView(top);

        LinearLayout controls = new LinearLayout(this);
        int play = !known ? R.drawable.ic_play_pause : player.playing ? R.drawable.ic_pause : R.drawable.ic_play;
        ui.round(controls, R.drawable.ic_volume_down, "Quieter", 48, false, () -> player.perform("quieter"));
        ui.round(controls, R.drawable.ic_prev, "Previous", 52, false, () -> player.perform("prev"));
        ui.round(controls, play, "Play or pause", 60, true, () -> player.perform("play"));
        ui.round(controls, R.drawable.ic_next, "Next", 52, false, () -> player.perform("next"));
        ui.round(controls, R.drawable.ic_volume_up, "Louder", 48, false, () -> player.perform("louder"));
        card.addView(controls);
    }

    private void drawPairing() {
        ui.section(page, "Choose your Mac");
        LinearLayout card = ui.card(page);
        if (!hub.canLook()) {
            stopLooking();
            ui.row(card, R.drawable.ic_laptop, Ui.BLUE, "No Wi-Fi", Hub.HOTSPOT_WORKS
                    ? "Join the same Wi-Fi as your Mac, or turn on this phone's hotspot and connect your Mac to it"
                    : "Join the same Wi-Fi as your Mac", null);
            return;
        }
        List<Object> now = Arrays.asList(hub.wifi(), hub.hotspot());
        if (!now.equals(lookingOn)) stopLooking();
        if (finder == null) {
            lookingOn = now;
            finder = new Finder(this, hub.wifi(), hub.hotspot(), (name, place) -> hub.main.post(() -> {
                if (!place.equals(macs.put(name, place))) draw();
            }));
        }
        macs.forEach((name, place) ->
                ui.row(card, R.drawable.ic_laptop, Ui.BLUE, name, "Tap to pair", () -> pairWith(place)));
        if (macs.isEmpty()) {
            LinearLayout row = ui.row(card, R.drawable.ic_laptop, Ui.BLUE, "Looking for your Mac…",
                    "Open Hop on your Mac and choose Pair Phone", null);
            row.addView(new ProgressBar(this), new LinearLayout.LayoutParams(ui.dp(28), ui.dp(28)));
        }
        ui.row(card, R.drawable.ic_keyboard, Ui.GREEN, "Type an address", "If your Mac isn't listed", this::askAddress);
    }

    @Override public void onRequestPermissionsResult(int request, String[] names, int[] results) {
        // After two refusals Android stops asking, so say where to find it.
        if (request == CALLS && !Calls.allowed(this)) {
            hub.toast("You can allow this later in App info > Permissions > Phone");
        }
    }

    private void stopLooking() {
        if (finder != null) finder.close();
        finder = null;
        macs.clear();
    }

    private void addTile() {
        getSystemService(StatusBarManager.class).requestAddTileService(
                new ComponentName(this, ClipTile.class), getString(R.string.send),
                Icon.createWithResource(this, R.drawable.ic_tile), getMainExecutor(), result -> {
                    if (result == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED) hub.toast("Already added");
                });
    }

    // Pairing

    private void askAddress() {
        EditText field = new EditText(this);
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        field.setHint("192.168.1.20:" + DEFAULT_PORT);
        new AlertDialog.Builder(this)
                .setTitle("Address shown on your Mac")
                .setView(field)
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Pair", (dialog, which) -> {
                    String[] parts = field.getText().toString().trim().split(":");
                    try {
                        int port = parts.length > 1 ? Integer.parseInt(parts[1]) : DEFAULT_PORT;
                        pairWith(new Finder.Place(
                                new InetSocketAddress(InetAddresses.parseNumericAddress(parts[0]), port),
                                hub.hotspot() == null ? hub.wifi() : null));
                    } catch (IllegalArgumentException e) {
                        hub.toast("That isn't a valid address");
                    }
                })
                .show();
    }

    private void pairWith(Finder.Place place) {
        if (pairing != null || !hub.canLook()) return;
        pairing = new Pairing(place);
        new Thread(pairing, "hop-pair").start();
    }

    /** One attempt. The key is kept only after someone has confirmed the code on both sides. */
    private final class Pairing implements Runnable {
        private final Finder.Place place;
        private AlertDialog dialog;
        private Link link;
        private String macName;
        private boolean confirmed;

        Pairing(Finder.Place place) { this.place = place; }

        @Override public void run() {
            try {
                Socket socket = Hub.dial(place);
                Link opened = Link.pair(socket);
                socket.setSoTimeout(120_000);
                hub.main.post(() -> showCode(opened));
                JSONObject reply = new JSONObject(opened.read());
                if (!reply.optString("t").equals("pair_ok")) throw new IOException("unexpected reply");
                hub.main.post(() -> {
                    macName = reply.optString("name", "Mac");
                    finishIfAgreed();
                });
            } catch (IOException | JSONException e) {
                hub.main.post(() -> end("Couldn't pair. Choose Pair Phone on your Mac, then try again."));
            }
        }

        private void showCode(Link opened) {
            link = opened;
            if (isDestroyed()) {
                end(null);
                return;
            }
            TextView code = ui.label(link.code.substring(0, 3) + " " + link.code.substring(3), 44, ui.text, 600);
            code.setGravity(Gravity.CENTER);
            code.setPadding(0, ui.dp(16), 0, ui.dp(8));
            dialog = new AlertDialog.Builder(MainActivity.this)
                    .setTitle("Does your Mac show this code?")
                    .setView(code)
                    .setCancelable(false)
                    .setNegativeButton("Cancel", (d, which) -> end(null))
                    .setPositiveButton("Codes match", null)
                    .show();
            Button match = dialog.getButton(AlertDialog.BUTTON_POSITIVE);
            match.setOnClickListener(view -> {
                match.setVisibility(View.GONE);
                dialog.setTitle("Now confirm on your Mac");
                confirmed = true;
                String message = Hub.message("pair_ok", "name", hub.phoneName()).toString();
                new Thread(() -> {
                    try {
                        link.send(message);
                        hub.main.post(this::finishIfAgreed);
                    } catch (IOException e) {
                        hub.main.post(() -> end("The connection was lost. Try again."));
                    }
                }).start();
            });
        }

        private void finishIfAgreed() {
            if (pairing != this || !confirmed || macName == null) return;
            hub.savePairing(link.newKey, macName, place);
            end(null);
        }

        private void end(String problem) {
            if (pairing != this) return;
            pairing = null;
            if (dialog != null) dialog.dismiss();
            if (link != null) {
                Link closing = link;
                new Thread(closing::close).start();
            }
            if (problem != null) hub.toast(problem);
        }
    }
}
