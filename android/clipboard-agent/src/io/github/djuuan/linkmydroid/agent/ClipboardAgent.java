package io.github.djuuan.linkmydroid.agent;

import android.content.ClipData;
import android.content.IClipboard;
import android.os.IBinder;
import android.os.ServiceManager;
import java.io.BufferedOutputStream;
import java.io.DataOutputStream;
import java.net.InetAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;

/**
 * Minimal privileged clipboard watcher run via `app_process` under local Wireless ADB (shell uid 2000).
 * Reads primary clipboard text changes in the background and streams them over localhost TCP
 * to LinkMyDroid's ClipboardAgentSupervisor (port 47829 by default) authenticated with a per-run token.
 */
public final class ClipboardAgent {
    public static void main(String[] args) throws Exception {
        int port = args.length >= 1 ? Integer.parseInt(args[0]) : 47829;
        String token = args.length >= 2 ? args[1] : "";

        IBinder binder = ServiceManager.getService("clipboard");
        if (binder == null) {
            System.err.println("LinkMyDroid ClipboardAgent: clipboard binder unavailable");
            System.exit(2);
        }
        IClipboard clipboard = IClipboard.Stub.asInterface(binder);

        String lastText = "";
        while (true) {
            try {
                ClipData clip = readPrimaryClip(clipboard);
                if (clip != null && clip.getItemCount() > 0) {
                    CharSequence cs = clip.getItemAt(0).getText();
                    if (cs != null) {
                        String text = cs.toString();
                        if (!text.isEmpty() && !text.equals(lastText)) {
                            lastText = text;
                            deliver(port, token, text);
                        }
                    }
                }
            } catch (Throwable t) {
                // Keep watching across transient Android framework errors
            }
            Thread.sleep(600);
        }
    }

    private static ClipData readPrimaryClip(IClipboard clipboard) {
        String pkg = "com.android.shell";
        try {
            // Android 13-16 signature: getPrimaryClip(String pkg, String attributionTag, int userId, int deviceId)
            return (ClipData) clipboard.getClass()
                .getMethod("getPrimaryClip", String.class, String.class, int.class, int.class)
                .invoke(clipboard, pkg, null, 0, 0);
        } catch (Throwable ignored) {}
        try {
            // Android 12 signature: getPrimaryClip(String pkg, int userId)
            return (ClipData) clipboard.getClass()
                .getMethod("getPrimaryClip", String.class, int.class)
                .invoke(clipboard, pkg, 0);
        } catch (Throwable ignored) {}
        try {
            // Android 11 signature: getPrimaryClip(String pkg, String attributionTag, int userId)
            return (ClipData) clipboard.getClass()
                .getMethod("getPrimaryClip", String.class, String.class, int.class)
                .invoke(clipboard, pkg, null, 0);
        } catch (Throwable ignored) {}
        return null;
    }

    private static void deliver(int port, String token, String text) {
        try (Socket s = new Socket(InetAddress.getByName("127.0.0.1"), port);
             DataOutputStream out = new DataOutputStream(new BufferedOutputStream(s.getOutputStream()))) {
            byte[] tokBytes = token.getBytes(StandardCharsets.UTF_8);
            byte[] txtBytes = text.getBytes(StandardCharsets.UTF_8);
            out.writeInt(tokBytes.length);
            out.write(tokBytes);
            out.writeInt(txtBytes.length);
            out.write(txtBytes);
            out.flush();
        } catch (Throwable ignored) {}
    }
}
