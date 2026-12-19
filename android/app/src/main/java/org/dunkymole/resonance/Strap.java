package org.dunkymole.resonance;

import android.annotation.SuppressLint;
import android.bluetooth.*;
import android.bluetooth.le.*;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelUuid;
import java.util.List;
import java.util.UUID;
import java.util.function.Consumer;

@SuppressLint("MissingPermission")
final class Strap {
    private static final UUID SERVICE = uuid("180d");
    private static final UUID MEASUREMENT = uuid("2a37");
    private static final UUID CLIENT_CONFIGURATION = uuid("2902");
    private final Context context;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Consumer<String> status;
    private final Consumer<byte[]> packets;
    private BluetoothLeScanner scanner;
    private BluetoothGatt connection;
    private boolean requested;

    Strap(Context context, Consumer<String> status, Consumer<byte[]> packets) {
        this.context = context;
        this.status = status;
        this.packets = packets;
    }

    void connect() {
        if (connection != null || scanner != null) return;
        BluetoothAdapter adapter = context.getSystemService(BluetoothManager.class).getAdapter();
        if (adapter == null || !adapter.isEnabled() || adapter.getBluetoothLeScanner() == null) {
            status.accept("Turn on Bluetooth to connect a strap.");
            return;
        }
        scanner = adapter.getBluetoothLeScanner();
        requested = true;
        try {
            scanner.startScan(List.of(new ScanFilter.Builder().setServiceUuid(new ParcelUuid(SERVICE)).build()),
                    new ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), scan);
            status.accept("Looking for a worn Polar H9 or H10…");
            main.postDelayed(scanTimeout, 20000);
        } catch (SecurityException | IllegalStateException error) {
            close();
            status.accept("Bluetooth is unavailable. Check Bluetooth and Nearby devices access.");
        }
    }

    private final Runnable scanTimeout = this::onScanTimeout;

    private void onScanTimeout() {
        stopScan();
        status.accept("No Polar H9 or H10 found. Wear the strap and try again.");
    }

    private void stopScan() {
        main.removeCallbacks(scanTimeout);
        if (scanner != null) {
            try { scanner.stopScan(scan); } catch (SecurityException | IllegalStateException ignored) {}
            scanner = null;
        }
    }

    void close() {
        requested = false;
        stopScan();
        if (connection != null) {
            connection.close();
            connection = null;
        }
    }

    private final ScanCallback scan = new ScanCallback() {
        @Override public void onScanResult(int type, ScanResult result) {
            main.post(() -> {
                if (!requested || scanner == null || connection != null) return;
                String name = result.getScanRecord() == null ? null : result.getScanRecord().getDeviceName();
                try {
                    if (name == null) name = result.getDevice().getName();
                    if (name == null || !(name.startsWith("Polar H9") || name.startsWith("Polar H10"))) return;
                    stopScan();
                    status.accept("Connecting to " + name + "…");
                    connection = result.getDevice().connectGatt(context, false, gatt, BluetoothDevice.TRANSPORT_LE);
                    if (connection == null) status.accept("Connection failed. Tap Connect strap to retry.");
                } catch (SecurityException error) {
                    close();
                    status.accept("Nearby devices access is required.");
                }
            });
        }

        @Override public void onScanFailed(int error) {
            main.post(() -> {
                if (scanner == null) return;
                stopScan();
                status.accept("Bluetooth scan failed. Tap Connect strap to retry.");
            });
        }
    };

    private void fail(BluetoothGatt device, String message) {
        if (connection != device) return;
        connection = null;
        device.close();
        status.accept(message);
    }

    private final BluetoothGattCallback gatt = new BluetoothGattCallback() {
        @Override public void onConnectionStateChange(BluetoothGatt device, int result, int state) {
            main.post(() -> {
                if (connection != device) return;
                try {
                    if (result == BluetoothGatt.GATT_SUCCESS && state == BluetoothProfile.STATE_CONNECTED) {
                        if (!device.discoverServices()) fail(device, "Heart rate service unavailable.");
                    } else {
                        fail(device, "Strap disconnected");
                        if (requested && result == BluetoothGatt.GATT_SUCCESS) connect();
                    }
                } catch (SecurityException error) {
                    fail(device, "Nearby devices access is required.");
                }
            });
        }

        @Override public void onServicesDiscovered(BluetoothGatt device, int result) {
            main.post(() -> {
                if (connection != device) return;
                try {
                    BluetoothGattService service = device.getService(SERVICE);
                    BluetoothGattCharacteristic measurement = service == null ? null : service.getCharacteristic(MEASUREMENT);
                    BluetoothGattDescriptor descriptor = measurement == null ? null
                            : measurement.getDescriptor(CLIENT_CONFIGURATION);
                    if (result != BluetoothGatt.GATT_SUCCESS || descriptor == null
                            || !device.setCharacteristicNotification(measurement, true)
                            || !subscribe(device, descriptor)) {
                        fail(device, "Could not subscribe to heart rate measurements.");
                    }
                } catch (SecurityException error) {
                    fail(device, "Nearby devices access is required.");
                }
            });
        }

        @Override public void onDescriptorWrite(BluetoothGatt device, BluetoothGattDescriptor descriptor, int result) {
            main.post(() -> {
                if (connection != device) return;
                if (result == BluetoothGatt.GATT_SUCCESS) status.accept("Strap connected · waiting for beats");
                else fail(device, "Could not subscribe to the strap. Check pairing and retry.");
            });
        }

        @Override public void onCharacteristicChanged(BluetoothGatt device, BluetoothGattCharacteristic characteristic,
                                                      byte[] value) {
            deliver(device, characteristic, value);
        }

        @Override @SuppressWarnings("deprecation")
        public void onCharacteristicChanged(BluetoothGatt device, BluetoothGattCharacteristic characteristic) {
            deliver(device, characteristic, characteristic.getValue());
        }

        private void deliver(BluetoothGatt device, BluetoothGattCharacteristic characteristic, byte[] value) {
            if (!MEASUREMENT.equals(characteristic.getUuid()) || value == null) return;
            byte[] copy = value.clone();
            main.post(() -> { if (device == connection) packets.accept(copy); });
        }
    };

    @SuppressWarnings("deprecation")
    private static boolean subscribe(BluetoothGatt gatt, BluetoothGattDescriptor descriptor) {
        byte[] enable = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE;
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            return gatt.writeDescriptor(descriptor, enable) == BluetoothStatusCodes.SUCCESS;
        }
        return descriptor.setValue(enable) && gatt.writeDescriptor(descriptor);
    }

    private static UUID uuid(String id) {
        return UUID.fromString("0000" + id + "-0000-1000-8000-00805f9b34fb");
    }
}
