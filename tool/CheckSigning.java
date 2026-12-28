import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HexFormat;

public final class CheckSigning {
    private static final class CheckFailed extends Exception {
        CheckFailed(String message) {
            super(message);
        }
    }

    private static String required(String name) throws CheckFailed {
        String value = System.getenv(name);
        if (value == null || value.isBlank()) {
            throw new CheckFailed("Missing " + name);
        }
        return value;
    }

    private static void verify(Path path) throws Exception {
        String alias = required("KEY_ALIAS");
        String expected = required("SIGNING_CERT_SHA256")
                .replaceAll("[:\\s]", "").toUpperCase(java.util.Locale.ROOT);
        if (!expected.matches("[0-9A-F]{64}")) {
            throw new CheckFailed("SIGNING_CERT_SHA256 is not a SHA-256 fingerprint.");
        }
        char[] storePassword = required("KEYSTORE_PASSWORD").toCharArray();
        char[] keyPassword = required("KEY_PASSWORD").toCharArray();
        KeyStore.PasswordProtection protection = new KeyStore.PasswordProtection(keyPassword);
        try {
            KeyStore store = KeyStore.getInstance(KeyStore.getDefaultType());
            try (InputStream input = Files.newInputStream(path)) {
                store.load(input, storePassword);
            } catch (Exception e) {
                throw new CheckFailed(
                        "Cannot open keystore. Check KEYSTORE_BASE64 and KEYSTORE_PASSWORD.");
            }
            if (!store.isKeyEntry(alias)) {
                throw new CheckFailed("KEY_ALIAS does not identify a key entry.");
            }
            KeyStore.Entry entry;
            try {
                entry = store.getEntry(alias, protection);
            } catch (Exception e) {
                throw new CheckFailed(
                        "Cannot unlock the private key. Check KEY_PASSWORD and KEY_ALIAS.");
            }
            if (!(entry instanceof KeyStore.PrivateKeyEntry)) {
                throw new CheckFailed("KEY_ALIAS does not identify a private key.");
            }
            KeyStore.PrivateKeyEntry privateKey = (KeyStore.PrivateKeyEntry) entry;
            byte[] fingerprint = MessageDigest.getInstance("SHA-256")
                    .digest(privateKey.getCertificate().getEncoded());
            byte[] expectedBytes = HexFormat.of().parseHex(expected);
            if (!MessageDigest.isEqual(fingerprint, expectedBytes)) {
                throw new CheckFailed(
                        "Keystore certificate does not match SIGNING_CERT_SHA256.");
            }
        } finally {
            Arrays.fill(storePassword, '\0');
            Arrays.fill(keyPassword, '\0');
            protection.destroy();
        }
    }

    public static void main(String[] args) {
        try {
            if (args.length != 1) {
                throw new CheckFailed("Expected a keystore path.");
            }
            verify(Path.of(args[0]));
            System.out.println("Keystore, private key and certificate fingerprint verified.");
        } catch (CheckFailed e) {
            System.err.println("Signing validation failed: " + e.getMessage());
            System.exit(1);
        } catch (Exception e) {
            System.err.println("Signing validation failed. Check the keystore configuration.");
            System.exit(1);
        }
    }
}
