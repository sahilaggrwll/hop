package dev.hop;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkRequest;
import android.net.TetheringInterface;
import android.net.TetheringManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.os.PowerManager;
import android.os.SystemClock;
import android.provider.Settings;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.util.Base64;
import android.widget.Toast;
import dev.hop.link.Link;
import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import org.json.JSONException;
import org.json.JSONObject;

/** Keeps the connection to the Mac, and what we know about it. One per process. */
final class Hub {
    private static Hub instance;

    static synchronized Hub get(Context context) {
        if (instance == null) instance = new Hub(context.getApplicationContext());
        return instance;
    }

    final Context app;
    final Handler main = new Handler(Looper.getMainLooper());
    final MacPlayer macPlayer;
    final Ringer ringer;

    /** Told on the main thread when anything on screen may need to change. */
    Runnable onChange = () -> { };

    private final SharedPreferences prefs;
    private final ExecutorService sender = Executors.newSingleThreadExecutor();
    private final PowerManager.WakeLock wakeLock;
    private volatile Network wifi;
    /** The name Android gives this phone's own hotspot, or null while it's off. */
    private volatile String hotspot;
    private volatile Link link;
    /** The Wi-Fi that link goes over, or null for the hotspot. */
    private volatile Network linkNetwork;
    private LinkService service;
    private Thread connector;
    private long lastNudge;
    private boolean retry;
    private volatile boolean watching;

    private Hub(Context app) {
        this.app = app;
        prefs = app.getSharedPreferences("hop", Context.MODE_PRIVATE);
        macPlayer = new MacPlayer(this);
        ringer = new Ringer(this);
        wakeLock = app.getSystemService(PowerManager.class)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "hop:message");
        wakeLock.setReferenceCounted(false);

        NetworkRequest request = new NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build();
        app.getSystemService(ConnectivityManager.class).registerNetworkCallback(request,
                new ConnectivityManager.NetworkCallback() {
                    @Override public void onAvailable(Network network) {
                        wifi = network;
                        retryNow();
                        changed();
                    }

                    @Override public void onLost(Network network) {
                        if (network.equals(linkNetwork)) hangUp();
                        if (!network.equals(wifi)) return;
                        wifi = null;
                        changed();
                    }
                });
        if (HOTSPOT_WORKS) watchHotspot();
    }

    /** Android tells apps about the phone's own hotspot only since version 16. */
    static final boolean HOTSPOT_WORKS = Build.VERSION.SDK_INT >= 36;

    private void watchHotspot() {
        app.getSystemService(TetheringManager.class).registerTetheringEventCallback(app.getMainExecutor(),
                new TetheringManager.TetheringEventCallback() {
                    @Override public void onTetheredInterfacesChanged(Set<TetheringInterface> interfaces) {
                        String now = null;
                        for (TetheringInterface each : interfaces) {
                            if (each.getType() == TetheringManager.TETHERING_WIFI) now = each.getInterface();
                        }
                        if (Objects.equals(now, hotspot)) return;
                        hotspot = now;
                        if (now != null) retryNow(); else if (linkNetwork == null) hangUp();
                        changed();
                    }
                });
    }

    // What we know

    boolean isPaired() { return prefs.contains("key"); }
    boolean isConnected() { return link != null; }
    /** There is a Wi-Fi or a hotspot that the Mac could be on. */
    boolean canLook() { return wifi != null || hotspot != null; }
    Network wifi() { return wifi; }
    String hotspot() { return hotspot; }
    String macName() { return prefs.getString("mac", "Mac"); }

    String phoneName() {
        String name = Settings.Global.getString(app.getContentResolver(), Settings.Global.DEVICE_NAME);
        return name == null || name.isEmpty() ? Build.MODEL : name;
    }

    void savePairing(byte[] key, String mac, Finder.Place place) {
        InetSocketAddress address = place.address();
        prefs.edit()
                .putString("key", Base64.encodeToString(key, Base64.NO_WRAP))
                .putString("mac", mac)
                .putString("host", address.getAddress().getHostAddress())
                .putInt("port", address.getPort())
                .apply();
        hangUp();
        retryNow();
        changed();
    }

    void forget() {
        prefs.edit().clear().apply();
        hangUp();
        changed();
    }

    void changed() { main.post(() -> onChange.run()); }

    // Sending

    /** Returns false if the Mac isn't connected. */
    boolean send(JSONObject message) {
        Link current = link;
        if (current == null) return false;
        stayAwake();
        sender.execute(() -> {
            try {
                current.send(message.toString());
            } catch (IOException e) {
                current.close(); // the reader notices and reconnects
            } catch (IllegalArgumentException e) {
                main.post(() -> toast("That's too long to send"));
            }
        });
        return true;
    }

    static JSONObject message(String type, Object... pairs) {
        try {
            JSONObject json = new JSONObject().put("t", type);
            for (int i = 0; i < pairs.length; i += 2) json.put((String) pairs[i], pairs[i + 1]);
            return json;
        } catch (JSONException e) {
            throw new IllegalArgumentException(e);
        }
    }

    /** A small picture as text, ready to go in a message. */
    static String encode(Drawable drawable, int size, Bitmap.CompressFormat format) {
        Bitmap bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        // Fill the square, cutting off the sides of a wide picture
        int w = Math.max(1, drawable.getIntrinsicWidth()), h = Math.max(1, drawable.getIntrinsicHeight());
        int x = Math.max(0, (size * w / Math.min(w, h) - size) / 2), y = Math.max(0, (size * h / Math.min(w, h) - size) / 2);
        drawable.setBounds(-x, -y, size + x, size + y);
        drawable.draw(new Canvas(bitmap));
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        bitmap.compress(format, 85, bytes);
        return Base64.encodeToString(bytes.toByteArray(), Base64.NO_WRAP);
    }

    void sendText(CharSequence text) {
        if (text == null || text.length() == 0) toast("Nothing to copy");
        else if (send(message("clip", "text", text.toString()))) toast("Copied to " + macName());
        else toast(macName() + " isn't connected");
    }

    void toast(String text) { Toast.makeText(app, text, Toast.LENGTH_SHORT).show(); }

    /** Long enough to get one message in or out while the phone sleeps. */
    private void stayAwake() { wakeLock.acquire(5000); }

    // Connecting

    /** The notification service keeps this process alive, so the connection lives and dies with it. */
    synchronized void attach(LinkService service) {
        this.service = service;
        if (connector == null) {
            connector = new Thread(this::connectLoop, "hop-connect");
            connector.start();
        }
        changed();
    }

    synchronized void detach() {
        service = null;
        if (connector != null) connector.interrupt();
        connector = null;
        hangUp();
        changed();
    }

    /** Something happened that makes it worth trying again before the usual wait is over. */
    void nudge() {
        send(message("pong")); // if connected, this finds out whether the Mac is still there
        if (link != null || !canLook()) return;
        long now = SystemClock.elapsedRealtime();
        if (now - lastNudge < 10_000) return;
        lastNudge = now;
        wakeLock.acquire(10_000); // long enough to look for the Mac while the phone sleeps
        retryNow();
    }

    /** While Hop is on screen, keep trying every few seconds. */
    void watch(boolean on) {
        watching = on;
        if (on) retryNow();
    }

    synchronized void retryNow() {
        retry = true; // remembered, in case a search is already under way
        notifyAll();
    }

    private void hangUp() {
        Link current = link;
        if (current != null) sender.execute(current::close);
    }

    private void connectLoop() {
        int failures = 0;
        while (!Thread.currentThread().isInterrupted()) {
            String key = prefs.getString("key", null);
            boolean ready = canLook() && key != null;
            boolean worked = ready && connect(Base64.decode(key, Base64.NO_WRAP));
            failures = worked ? 0 : failures + 1;
            // 2s, 4s, 8s ... up to 5 minutes. Wi-Fi, a hotspot, the screen or a notification cuts it short.
            long longest = watching ? 3000 : 300_000;
            long wait = ready ? Math.min(longest, 1000L << Math.min(failures, 9)) : 0;
            try {
                synchronized (this) {
                    if (!retry) wait(wait); // 0 waits until there is somewhere to look and a paired Mac
                    retry = false;
                }
            } catch (InterruptedException e) {
                return;
            }
        }
    }

    /** Tries the last known address, then looks for the Mac. Returns once disconnected. */
    private boolean connect(byte[] key) {
        InetSocketAddress last = new InetSocketAddress(prefs.getString("host", ""), prefs.getInt("port", 0));
        Network joined = wifi;
        if (joined != null && tryPlace(new Finder.Place(last, joined), key)) return true;
        LinkedBlockingQueue<Finder.Place> found = new LinkedBlockingQueue<>();
        List<Finder.Place> tried = new ArrayList<>();
        try (Finder finder = new Finder(app, wifi, hotspot, (name, place) -> found.add(place))) {
            long end = SystemClock.elapsedRealtime() + 6000;
            for (long left = 6000; left > 0; left = end - SystemClock.elapsedRealtime()) {
                Finder.Place place = found.poll(left, TimeUnit.MILLISECONDS);
                if (place == null || tried.contains(place)) continue;
                tried.add(place);
                if (tryPlace(place, key)) return true;
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
        return false;
    }

    static Socket dial(Finder.Place place) throws IOException {
        Socket socket = place.network() == null ? new Socket() : place.network().getSocketFactory().createSocket();
        try {
            socket.connect(place.address(), 3000);
            socket.setSoTimeout(8000);
            // A Mac that crashed or left the Wi-Fi says nothing. Give up once it hasn't confirmed a message for 4s.
            try (ParcelFileDescriptor file = ParcelFileDescriptor.fromSocket(socket)) {
                Os.setsockoptInt(file.getFileDescriptor(), OsConstants.IPPROTO_TCP, OsConstants.TCP_USER_TIMEOUT, 4000);
            }
            return socket;
        } catch (IOException e) {
            socket.close();
            throw e;
        } catch (ErrnoException e) {
            socket.close();
            throw new IOException(e);
        }
    }

    private boolean tryPlace(Finder.Place place, byte[] key) {
        InetSocketAddress address = place.address();
        if (address.isUnresolved() || address.getPort() == 0) return false;
        Link opened = null;
        try {
            Socket socket = dial(place);
            opened = Link.open(socket, key);
            opened.send(message("hello", "name", phoneName()).toString());
            JSONObject hello = new JSONObject(opened.read()); // fails unless it's our Mac
            socket.setSoTimeout(200_000); // the Mac pings every 90 seconds
            SharedPreferences.Editor edit = prefs.edit().putString("mac", hello.optString("name", macName()));
            // A hotspot hands out new addresses each time, so keep the one from Wi-Fi.
            if (place.network() != null) {
                edit.putString("host", address.getAddress().getHostAddress()).putInt("port", address.getPort());
            }
            edit.apply();
        } catch (IOException | JSONException e) {
            if (opened != null) opened.close();
            return false;
        }
        linkNetwork = place.network();
        link = opened;
        main.post(() -> { if (service != null) service.sendEverything(); });
        changed();
        try {
            while (true) {
                JSONObject message = new JSONObject(opened.read());
                stayAwake();
                if (message.optString("t").equals("ping")) send(message("pong"));
                else main.post(() -> handle(message));
            }
        } catch (EOFException e) {
            // The Mac said goodbye
        } catch (IOException | JSONException e) {
            main.post(() -> { if (service != null) service.linkLost(); });
        }
        wakeLock.acquire(15_000); // long enough to try again a few times while the phone sleeps
        link = null;
        opened.close();
        main.post(macPlayer::clear);
        changed();
        return true;
    }

    // Receiving, on the main thread

    private void handle(JSONObject message) {
        if (service == null) return;
        String key = message.optString("key");
        String text = message.optString("text");
        switch (message.optString("t")) {
            case "reply" -> service.reply(key, text);
            case "dismiss" -> service.dismiss(key);
            case "clip" -> app.getSystemService(ClipboardManager.class)
                    .setPrimaryClip(ClipData.newPlainText(macName(), text));
            case "ring" -> {
                if (message.optBoolean("on")) ringer.start(); else ringer.stop();
            }
            case "call_cmd" -> service.call(key, message.optString("cmd").equals("accept"));
            case "media_cmd" -> service.phonePlayer.perform(message.optString("cmd"));
            case "mac_media" -> macPlayer.update(message);
            case "note" -> toast(text);
            default -> { } // sent by a newer Mac app
        }
    }
}
