package dev.hop;

import android.content.Context;
import android.net.Network;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import dev.hop.link.Ask;
import java.io.IOException;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;

/** Looks for Macs running Hop until closed. */
final class Finder implements AutoCloseable, NsdManager.DiscoveryListener {
    /** Where a Mac is. There is no network for one that's connected to this phone's own hotspot. */
    record Place(InetSocketAddress address, Network network) { }

    interface Found { void mac(String name, Place place); }

    private static final Executor DIRECT = Runnable::run;

    private final NsdManager nsd;
    private Ask ask;
    private final Found found;
    private final List<NsdManager.ServiceInfoCallback> lookups = new ArrayList<>();
    private boolean closed;

    /** Looks on the Wi-Fi this phone has joined and on its own hotspot. Either can be null. */
    Finder(Context context, Network network, String hotspot, Found found) {
        this.found = found;
        if (hotspot != null) askOn(hotspot);
        nsd = context.getSystemService(NsdManager.class);
        if (network != null) nsd.discoverServices("_hop._tcp", NsdManager.PROTOCOL_DNS_SD, network, DIRECT, this);
    }

    private void askOn(String hotspot) {
        try {
            NetworkInterface on = NetworkInterface.getByName(hotspot);
            if (on == null) return;
            Ask asking = ask = new Ask(on);
            new Thread(() -> asking.run((name, address) -> found.mac(name, new Place(address, null))), "hop-ask").start();
        } catch (IOException e) {
            // It was just turned off
        }
    }

    @Override public synchronized void onServiceFound(NsdServiceInfo service) {
        if (closed) return;
        NsdManager.ServiceInfoCallback lookup = new NsdManager.ServiceInfoCallback() {
            @Override public void onServiceUpdated(NsdServiceInfo info) {
                for (InetAddress address : info.getHostAddresses()) {
                    if (address instanceof Inet4Address) {
                        found.mac(info.getServiceName(),
                                new Place(new InetSocketAddress(address, info.getPort()), info.getNetwork()));
                    }
                }
            }

            @Override public void onServiceInfoCallbackRegistrationFailed(int error) { forget(this); }
            @Override public void onServiceLost() { }
            @Override public void onServiceInfoCallbackUnregistered() { }
        };
        lookups.add(lookup);
        nsd.registerServiceInfoCallback(service, DIRECT, lookup);
    }

    private synchronized void forget(NsdManager.ServiceInfoCallback lookup) { lookups.remove(lookup); }

    @Override public synchronized void close() {
        if (closed) return;
        closed = true;
        if (ask != null) ask.close();
        for (NsdManager.ServiceInfoCallback lookup : lookups) nsd.unregisterServiceInfoCallback(lookup);
        lookups.clear();
        try {
            nsd.stopServiceDiscovery(this);
        } catch (IllegalArgumentException ignored) {
            // It never started
        }
    }

    @Override public void onServiceLost(NsdServiceInfo service) { }
    @Override public void onDiscoveryStarted(String type) { }
    @Override public void onDiscoveryStopped(String type) { }
    @Override public void onStartDiscoveryFailed(String type, int error) { }
    @Override public void onStopDiscoveryFailed(String type, int error) { }
}
