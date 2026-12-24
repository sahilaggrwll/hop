package dev.hop.link;

import java.io.Closeable;
import java.io.DataInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.math.BigInteger;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.ECParameterSpec;
import java.security.spec.ECPoint;
import java.security.spec.ECPublicKeySpec;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.KeyAgreement;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * The encrypted connection to the Mac. The wire format is described in
 * mac/Sources/HopCore/Crypto.swift. Change both together.
 *
 * Plain Java with no Android imports, so test/ can run it on a computer.
 */
public final class Link implements Closeable {
    private static final byte VERSION = 1;
    private static final int PUB = 65, NONCE = 32, TAG = 16, MAX_FRAME = 1 << 20;

    private final Socket socket;
    private final DataInputStream in;
    private final OutputStream out;
    private SecretKeySpec sendKey, recvKey;
    private long sent, received;

    /** Set while pairing: the digits to compare, and the key to keep once both sides agree. */
    public String code;
    public byte[] newKey;

    private Link(Socket socket) throws IOException {
        this.socket = socket;
        socket.setTcpNoDelay(true);
        in = new DataInputStream(socket.getInputStream());
        out = socket.getOutputStream();
    }

    /** Opens a session with a Mac that is already paired. Closes the socket on failure. */
    public static Link open(Socket socket, byte[] key) throws IOException {
        try {
            Link link = new Link(socket);
            KeyPair mine = newKeyPair();
            byte[] hello = concat(new byte[] {VERSION, 'S'}, encode(mine), random(NONCE));
            link.write(hello);
            byte[] reply = link.readFrame(PUB + NONCE);
            if (reply.length != PUB + NONCE) throw new IOException("bad reply");
            byte[] shared = agree(mine, Arrays.copyOf(reply, PUB));
            link.setKeys(concat(shared, key), sha256(hello, reply));
            return link;
        } catch (GeneralSecurityException e) {
            socket.close();
            throw new IOException(e);
        } catch (IOException e) {
            socket.close();
            throw e;
        }
    }

    /**
     * Starts pairing. The phone commits to its key before it sees the Mac's, so someone in
     * the middle cannot search for a key that makes the two codes match.
     */
    public static Link pair(Socket socket) throws IOException {
        try {
            Link link = new Link(socket);
            KeyPair mine = newKeyPair();
            byte[] reveal = concat(encode(mine), random(NONCE));
            byte[] commit = sha256(reveal);
            link.write(concat(new byte[] {VERSION, 'P'}, commit));
            byte[] reply = link.readFrame(PUB + NONCE);
            if (reply.length != PUB + NONCE) throw new IOException("bad reply");
            link.write(reveal);
            byte[] shared = agree(mine, Arrays.copyOf(reply, PUB));
            byte[] transcript = sha256(commit, reply, reveal);
            link.setKeys(shared, transcript);
            byte[] digits = hkdf(shared, transcript, "hop/1 code", 8);
            link.code = String.format("%06d",
                    new BigInteger(1, digits).mod(BigInteger.valueOf(1_000_000)).intValue());
            link.newKey = hkdf(shared, transcript, "hop/1 key", 32);
            return link;
        } catch (GeneralSecurityException e) {
            socket.close();
            throw new IOException(e);
        } catch (IOException e) {
            socket.close();
            throw e;
        }
    }

    public synchronized void send(String json) throws IOException {
        byte[] plain = json.getBytes(StandardCharsets.UTF_8);
        if (plain.length + TAG > MAX_FRAME) throw new IllegalArgumentException("message too long");
        try {
            write(crypt(Cipher.ENCRYPT_MODE, sendKey, sent, plain));
            sent++;
        } catch (GeneralSecurityException e) {
            throw new IOException(e);
        }
    }

    /** Blocks until the next message. Call from one thread only. */
    public String read() throws IOException {
        byte[] frame = readFrame(MAX_FRAME);
        try {
            byte[] plain = crypt(Cipher.DECRYPT_MODE, recvKey, received, frame);
            received++;
            return new String(plain, StandardCharsets.UTF_8);
        } catch (GeneralSecurityException e) {
            throw new IOException("message failed its check", e);
        }
    }

    @Override public void close() {
        try { socket.close(); } catch (IOException ignored) { }
    }

    // Framing

    private void write(byte[] payload) throws IOException {
        out.write(ByteBuffer.allocate(4 + payload.length).putInt(payload.length).put(payload).array());
        out.flush();
    }

    private byte[] readFrame(int max) throws IOException {
        int length = in.readInt();
        if (length <= 0 || length > max) throw new IOException("bad frame length");
        byte[] frame = new byte[length];
        in.readFully(frame);
        return frame;
    }

    // Crypto

    private void setKeys(byte[] secret, byte[] transcript) throws GeneralSecurityException {
        sendKey = new SecretKeySpec(hkdf(secret, transcript, "hop/1 c2s", 32), "AES");
        recvKey = new SecretKeySpec(hkdf(secret, transcript, "hop/1 s2c", 32), "AES");
    }

    private static byte[] crypt(int mode, SecretKeySpec key, long counter, byte[] data)
            throws GeneralSecurityException {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        byte[] nonce = ByteBuffer.allocate(12).putInt(0).putLong(counter).array();
        cipher.init(mode, key, new GCMParameterSpec(TAG * 8, nonce));
        return cipher.doFinal(data);
    }

    private static byte[] hkdf(byte[] secret, byte[] salt, String info, int length)
            throws GeneralSecurityException {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(salt, "HmacSHA256"));
        byte[] prk = mac.doFinal(secret);
        mac.init(new SecretKeySpec(prk, "HmacSHA256"));
        mac.update(info.getBytes(StandardCharsets.UTF_8));
        mac.update((byte) 1);
        return Arrays.copyOf(mac.doFinal(), length); // one block is enough: length <= 32
    }

    private static KeyPair newKeyPair() throws GeneralSecurityException {
        KeyPairGenerator generator = KeyPairGenerator.getInstance("EC");
        generator.initialize(new ECGenParameterSpec("secp256r1"));
        return generator.generateKeyPair();
    }

    private static byte[] encode(KeyPair pair) {
        ECPoint point = ((ECPublicKey) pair.getPublic()).getW();
        return concat(new byte[] {4}, fixed(point.getAffineX()), fixed(point.getAffineY()));
    }

    private static byte[] agree(KeyPair mine, byte[] theirs) throws GeneralSecurityException {
        if (theirs[0] != 4) throw new GeneralSecurityException("bad key");
        ECParameterSpec curve = ((ECPublicKey) mine.getPublic()).getParams();
        ECPoint point = new ECPoint(
                new BigInteger(1, Arrays.copyOfRange(theirs, 1, 33)),
                new BigInteger(1, Arrays.copyOfRange(theirs, 33, 65)));
        requireOnCurve(point, curve);
        KeyAgreement agreement = KeyAgreement.getInstance("ECDH");
        agreement.init(mine.getPrivate());
        agreement.doPhase(
                KeyFactory.getInstance("EC").generatePublic(new ECPublicKeySpec(point, curve)), true);
        return agreement.generateSecret();
    }

    private static void requireOnCurve(ECPoint point, ECParameterSpec curve)
            throws GeneralSecurityException {
        BigInteger p = ((java.security.spec.ECFieldFp) curve.getCurve().getField()).getP();
        BigInteger x = point.getAffineX(), y = point.getAffineY();
        BigInteger right = x.pow(3).add(curve.getCurve().getA().multiply(x)).add(curve.getCurve().getB());
        if (x.compareTo(p) >= 0 || y.compareTo(p) >= 0 || !y.pow(2).subtract(right).mod(p).equals(BigInteger.ZERO)) {
            throw new GeneralSecurityException("key is not on the curve");
        }
    }

    private static byte[] fixed(BigInteger value) {
        byte[] raw = value.toByteArray(), result = new byte[32];
        int length = Math.min(raw.length, 32);
        System.arraycopy(raw, raw.length - length, result, 32 - length, length);
        return result;
    }

    private static byte[] random(int length) {
        byte[] bytes = new byte[length];
        new SecureRandom().nextBytes(bytes);
        return bytes;
    }

    private static byte[] sha256(byte[]... parts) throws GeneralSecurityException {
        return MessageDigest.getInstance("SHA-256").digest(concat(parts));
    }

    private static byte[] concat(byte[]... parts) {
        int length = 0;
        for (byte[] part : parts) length += part.length;
        ByteBuffer buffer = ByteBuffer.allocate(length);
        for (byte[] part : parts) buffer.put(part);
        return buffer.array();
    }
}
