package org.lanternplayer.android;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.AtomicFile;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import org.json.JSONObject;

/** The filename and authenticated data both bind the record to this installation's profile. */
final class QuickSetupStore implements QuickSetup.Storage {
    private static final String ALIAS = "lantern-quick-setup-v1";
    private final File directory;

    QuickSetupStore(File directory) { this.directory = directory; }

    private static SecretKey key() throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (store.containsAlias(ALIAS)) return (SecretKey) store.getKey(ALIAS, null);
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build());
        return generator.generateKey();
    }

    private AtomicFile file(String scope) {
        if (!scope.matches("[a-f0-9]{64}")) throw new IllegalArgumentException();
        return new AtomicFile(new File(directory, ALIAS + "-" + scope));
    }

    static byte[] seal(SecretKey key, String scope, JSONObject state) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key);
        cipher.updateAAD(scope.getBytes(StandardCharsets.UTF_8));
        byte[] body = cipher.doFinal(state.toString().getBytes(StandardCharsets.UTF_8));
        byte[] iv = cipher.getIV();
        if (iv.length != 12) throw new IllegalStateException();
        byte[] record = Arrays.copyOf(iv, iv.length + body.length);
        System.arraycopy(body, 0, record, iv.length, body.length);
        return record;
    }

    static JSONObject open(SecretKey key, String scope, byte[] record) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, record, 0, 12));
        cipher.updateAAD(scope.getBytes(StandardCharsets.UTF_8));
        return new JSONObject(new String(cipher.doFinal(record, 12, record.length - 12), StandardCharsets.UTF_8));
    }

    public synchronized JSONObject read(String scope) throws Exception {
        byte[] record;
        try { record = file(scope).readFully(); }
        catch (java.io.FileNotFoundException missing) { return new JSONObject(); }
        try { return open(key(), scope, record); }
        catch (javax.crypto.AEADBadTagException | org.json.JSONException | IllegalArgumentException corrupt) {
            // A replaced Keystore key or damaged record cannot authorize any provider.
            return new JSONObject();
        }
    }

    public synchronized void write(String scope, JSONObject state) throws Exception {
        AtomicFile file = file(scope);
        byte[] record = seal(key(), scope, state);
        FileOutputStream out = file.startWrite();
        try {
            out.write(record);
            file.finishWrite(out);
        } catch (Exception failure) {
            file.failWrite(out);
            throw failure;
        }
        if (!Arrays.equals(record, file.readFully())) throw new java.io.IOException();
        open(key(), scope, record);
    }
}
