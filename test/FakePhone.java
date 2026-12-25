import dev.hop.link.Ask;
import dev.hop.link.Link;
import java.io.DataInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.Inet4Address;
import java.net.NetworkInterface;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Collections;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

/** Plays the phone against the real Mac server. See run.sh. */
public class FakePhone {
    static int port, passed;

    /** Asks as the phone does on its own hotspot. */
    static void finds() throws Exception {
        for (NetworkInterface on : Collections.list(NetworkInterface.getNetworkInterfaces())) {
            if (!on.isUp() || on.isLoopback() || on.isPointToPoint() || !on.supportsMulticast()
                    || on.inetAddresses().noneMatch(Inet4Address.class::isInstance)) continue;
            LinkedBlockingQueue<Integer> found = new LinkedBlockingQueue<>();
            try (Ask ask = new Ask(on)) {
                new Thread(() -> ask.run((name, address) -> { if (name.startsWith("Test Mac")) found.add(address.getPort()); })).start();
                Integer answer = found.poll(5, TimeUnit.SECONDS);
                check("a direct question finds the Mac", answer != null && answer == port);
            }
            return;
        }
        System.out.println("  skip  a direct question finds the Mac (no Wi-Fi)");
    }

    public static void main(String[] args) throws Exception {
        port = Integer.parseInt(args[0]);
        Path keyFile = Path.of(args[2]);
        switch (args[1]) {
            case "pair" -> {
                finds();
                Link link = Link.pair(dial());
                System.out.println("code " + link.code);
                link.send("{\"t\":\"pair_ok\",\"name\":\"Fake Phone\"}");
                check("Mac confirms pairing", link.read().contains("pair_ok"));
                Files.write(keyFile, link.newKey);
                Thread.sleep(300);
                session(Files.readAllBytes(keyFile));
                refusals(Files.readAllBytes(keyFile));
                refused("pairing is refused once paired", () -> Link.pair(dial()));
            }
            case "nopair" -> {
                refused("pairing is refused unless asked for", () -> Link.pair(dial()));
                refused("session is refused with no phone paired", () -> Link.open(dial(), new byte[32]));
            }
            case "deny" -> {
                Link link = Link.pair(dial());
                refused("saying the codes differ ends pairing", link::read);
            }
        }
        System.out.println(passed + " checks passed");
    }

    static void session(byte[] key) throws Exception {
        Link link = Link.open(dial(), key);
        link.send("{\"t\":\"hello\",\"name\":\"Fake Phone\"}");
        check("session opens after pairing", link.read().contains("hello"));
        link.send("{\"t\":\"clip\",\"text\":\"héllo 👋 नमस्ते\"}");
        check("emoji and other scripts survive", link.read().contains("héllo 👋 नमस्ते"));
        String big = "x".repeat(900_000);
        link.send("{\"t\":\"clip\",\"text\":\"" + big + "\"}");
        check("large message survives", link.read().contains(big));
        for (int i = 0; i < 500; i++) link.send("{\"t\":\"n\",\"i\":" + i + "}");
        boolean ordered = true;
        for (int i = 0; i < 500; i++) ordered &= link.read().matches(".*\"i\":" + i + "[,}].*");
        check("500 quick messages arrive in order", ordered);

        Link second = Link.open(dial(), key);
        second.send("{\"t\":\"hello\",\"name\":\"Fake Phone\"}");
        check("reconnecting works", second.read().contains("hello"));
        refused("the old connection is dropped", link::read);
        second.close();
    }

    static void refusals(byte[] key) throws Exception {
        byte[] wrong = key.clone();
        wrong[0] ^= 1;
        refused("wrong key is refused", () -> {
            Link link = Link.open(dial(), wrong);
            link.send("{\"t\":\"hello\"}");
            return link.read();
        });
        refused("junk is refused", () -> {
            Socket socket = dial();
            socket.getOutputStream().write("GET / HTTP/1.1\r\n\r\n".getBytes());
            return new DataInputStream(socket.getInputStream()).readByte();
        });
        refused("a changed byte is refused", () -> viaProxy(key, false));
        refused("a repeated message is refused", () -> viaProxy(key, true));
    }

    /** Someone on the Wi-Fi who relays frames, then alters or repeats the last one. */
    static String viaProxy(byte[] key, boolean repeat) throws Exception {
        try (ServerSocket trap = new ServerSocket(0)) {
            Thread relay = new Thread(() -> {
                try (Socket phone = trap.accept(); Socket mac = dial()) {
                    Thread back = new Thread(() -> {
                        try { mac.getInputStream().transferTo(phone.getOutputStream()); phone.close(); }
                        catch (IOException ignored) { }
                    });
                    back.start();
                    DataInputStream in = new DataInputStream(phone.getInputStream());
                    OutputStream out = mac.getOutputStream();
                    for (int i = 0; ; i++) {
                        byte[] frame = new byte[in.readInt()];
                        in.readFully(frame);
                        if (i == 2 && !repeat) frame[3] ^= 1;
                        byte[] raw = ByteBuffer.allocate(4 + frame.length).putInt(frame.length).put(frame).array();
                        out.write(raw);
                        if (i == 2 && repeat) out.write(raw);
                    }
                } catch (IOException ignored) { }
            });
            relay.start();
            Link link = Link.open(new Socket("127.0.0.1", trap.getLocalPort()), key);
            link.send("{\"t\":\"hello\"}");
            check("relayed session opens", link.read().contains("hello"));
            link.send("{\"t\":\"clip\",\"text\":\"pay 100\"}");
            if (repeat) check("first copy is accepted", link.read().contains("pay 100"));
            return link.read();
        }
    }

    static Socket dial() throws IOException {
        Socket socket = new Socket("127.0.0.1", port);
        socket.setSoTimeout(5000);
        return socket;
    }

    static void check(String what, boolean ok) {
        System.out.println((ok ? "  ok    " : "  FAIL  ") + what);
        if (!ok) System.exit(1);
        passed++;
    }

    interface Attempt { Object run() throws Exception; }

    static void refused(String what, Attempt attempt) throws Exception {
        boolean closed = false;
        try { attempt.run(); }
        catch (java.net.SocketTimeoutException e) { System.out.println("  (timed out, not refused)"); }
        catch (IOException e) { closed = true; }
        check(what, closed);
    }
}
