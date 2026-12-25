package dev.hop.link;

import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.DatagramPacket;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.MulticastSocket;
import java.net.NetworkInterface;
import java.net.SocketTimeoutException;
import java.nio.BufferUnderflowException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/**
 * Asks the devices on one network whether they run Hop, with a plain Bonjour question. Android's own search doesn't
 * reach devices connected to the phone's hotspot.
 *
 * Plain Java with no Android imports, so test/ can run it on a computer.
 */
public final class Ask implements Closeable {
    public interface Found { void mac(String name, InetSocketAddress address); }

    private static final String[] SERVICE = {"_hop", "_tcp", "local"};
    private static final int PTR = 12, SRV = 33, IN = 1;

    private final MulticastSocket socket;

    public Ask(NetworkInterface on) throws IOException {
        socket = new MulticastSocket(new InetSocketAddress(ownAddress(on), 0));
        socket.setNetworkInterface(on);
        socket.setSoTimeout(1000);
    }

    /** Asks every second and passes on each answer, until closed. */
    public void run(Found found) {
        try {
            byte[] question = question();
            InetAddress everyone = InetAddress.getByAddress(new byte[] {(byte) 224, 0, 0, (byte) 251});
            while (!socket.isClosed()) {
                socket.send(new DatagramPacket(question, question.length, everyone, 5353));
                long end = System.nanoTime() + 1_000_000_000L;
                try {
                    while (System.nanoTime() < end) {
                        DatagramPacket answer = new DatagramPacket(new byte[9000], 9000);
                        socket.receive(answer);
                        read(answer, found);
                    }
                } catch (SocketTimeoutException e) {
                    // Nobody else answered, so ask again
                }
            }
        } catch (IOException e) {
            // Closed, or the network went away
        }
    }

    @Override public void close() { socket.close(); }

    private static InetAddress ownAddress(NetworkInterface on) throws IOException {
        for (InetAddress address : Collections.list(on.getInetAddresses())) {
            if (address instanceof Inet4Address) return address;
        }
        throw new IOException("no address on " + on.getName());
    }

    private static byte[] question() throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        DataOutputStream out = new DataOutputStream(bytes);
        for (int field : new int[] {0, 0, 1, 0, 0, 0}) out.writeShort(field); // one question
        for (String part : SERVICE) {
            out.writeByte(part.length());
            out.writeBytes(part);
        }
        out.writeByte(0);
        out.writeShort(PTR);
        out.writeShort(IN);
        return bytes.toByteArray();
    }

    /** The answer names each service and its port. The Mac's address is where the answer came from. */
    private static void read(DatagramPacket packet, Found found) {
        ByteBuffer in = ByteBuffer.wrap(packet.getData(), 0, packet.getLength());
        try {
            in.getInt();
            int questions = in.getShort(), records = in.getShort() + in.getShort() + in.getShort();
            for (int i = 0; i < questions; i++) {
                name(in);
                in.getInt();
            }
            for (int i = 0; i < records; i++) {
                String[] name = name(in);
                int type = in.getShort();
                in.getShort();
                in.getInt();
                int length = in.getShort() & 0xFFFF, next = in.position() + length;
                if (type == SRV && isHop(name)) {
                    int port = in.getShort(in.position() + 4) & 0xFFFF;
                    if (port != 0) found.mac(name[0], new InetSocketAddress(packet.getAddress(), port));
                }
                in.position(next);
            }
        } catch (BufferUnderflowException | IllegalArgumentException | IndexOutOfBoundsException e) {
            // Not a proper answer
        }
    }

    private static boolean isHop(String[] name) {
        return name.length == 4 && name[1].equalsIgnoreCase(SERVICE[0]) && name[2].equalsIgnoreCase(SERVICE[1])
                && name[3].equalsIgnoreCase(SERVICE[2]);
    }

    /** Reads a name and moves past it. Names can point back to an earlier part of the packet. */
    private static String[] name(ByteBuffer in) {
        List<String> parts = new ArrayList<>();
        int end = -1;
        for (int hops = 0; hops < 32; hops++) {
            int length = in.get() & 0xFF;
            if (length == 0) {
                if (end >= 0) in.position(end);
                return parts.toArray(new String[0]);
            }
            if (length >= 0xC0) {
                int to = (length & 0x3F) << 8 | in.get() & 0xFF;
                if (end < 0) end = in.position();
                in.position(to);
            } else {
                byte[] part = new byte[length];
                in.get(part);
                parts.add(new String(part, StandardCharsets.UTF_8));
            }
        }
        throw new IllegalArgumentException("endless name");
    }
}
