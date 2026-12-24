package dev.hop;

import android.content.Context;
import android.net.Network;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;

/** Looks for Macs running Hop on this Wi-Fi until closed. */
final class Finder implements AutoCloseable, NsdManager.DiscoveryListener {
    interface Found { void mac(String name, InetSocketAddress address); }

    private static final Executor DIRECT = Runnable::run;

    private final NsdManager nsd;
    private final Found found;
    private final List<NsdManager.ServiceInfoCallback> lookups = new ArrayList<>();
    private boolean closed;

    Finder(Context context, Network network, Found found) {
        this.found = found;
        nsd = context.getSystemService(NsdManager.class);
        nsd.discoverServices("_hop._tcp", NsdManager.PROTOCOL_DNS_SD, network, DIRECT, this);
    }

    @Override public synchronized void onServiceFound(NsdServiceInfo service) {
        if (closed) return;
        NsdManager.ServiceInfoCallback lookup = new NsdManager.ServiceInfoCallback() {
            @Override public void onServiceUpdated(NsdServiceInfo info) {
                for (InetAddress address : info.getHostAddresses()) {
                    if (address instanceof Inet4Address) {
                        found.mac(info.getServiceName(), new InetSocketAddress(address, info.getPort()));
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
