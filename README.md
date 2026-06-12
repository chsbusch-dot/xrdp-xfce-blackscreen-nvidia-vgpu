# xrdp + XFCE black screen fix on multi-GPU VMs (VMware SVGA + NVIDIA vGPU)

A working fix for an xrdp session that connects, shows a **black screen**, then drops, on an Ubuntu VM that has **two graphics adapters**: the VMware SVGA virtual display and an NVIDIA vGPU.

If your `Xorg` log shows this, you are in the right place:

```
Cannot run in framebuffer mode. Please specify busIDs for all framebuffer devices
```

or, after you try disabling Glamor:

```
undefined symbol: glamor_xv_init
```

## The symptom

You install `xrdp` and an XFCE desktop on an Ubuntu VM, connect from a client (for example the macOS Windows App / RDP client), authenticate, and get a black screen that disconnects after a few seconds. The desktop never paints.

## Why it happens

`xorgxrdp` (xrdp's X server driver) tries to bring up hardware acceleration (DRI3 / Glamor) on `/dev/dri/renderD128`, which on these VMs resolves to the VMware SVGA adapter. During DRI3 init it spins up a secondary GPU screen using the `modesetting` driver. Because the VM has **two** adapters present (VMware SVGA and the NVIDIA vGPU) and no PCI BusID is pinned for that second screen, Xorg's autoconfiguration cannot decide which device to bind, throws `Cannot run in framebuffer mode`, and the X server dies immediately.

The naive workaround (disabling Glamor entirely) makes it worse: the `xorgxrdp` modules then fail to load at all with `undefined symbol: glamor_xv_init`, Xorg falls back to the real `vmware` / `nvidia` drivers, and you hit the same multi-GPU framebuffer crash from the other direction.

## The fix

The trick is to **load Glamor so the module symbols resolve, but force the driver into software rendering** so it never opens a DRM/KMS master node, and to **isolate xrdp's Xorg from the system-wide NVIDIA config** so it cannot try to bind the vGPU.

Three changes, all confirmed working on a VM with both adapters:

### 1. Keep Glamor loaded (resolves the symbol dependency)

In `/etc/X11/xrdp/xorg.conf`, the `Module` section must still load `glamoregl`. On a stock install this line is already present; do not remove it. Removing it is what triggers `undefined symbol: glamor_xv_init`.

```
Section "Module"
    Load "glamoregl"
EndSection
```

### 2. Force safe software rendering (avoids the multi-GPU framebuffer crash)

In the `Device` section of `/etc/X11/xrdp/xorg.conf` (the one using `Driver "xorgxrdp"`), add three options:

```
Option "DRI"    "0"
Option "DRI3"   "0"
Option "Glamor" "off"
```

This stops `xorgxrdp` from probing or opening DRM/KMS master nodes (`/dev/dri/card0`, `/dev/dri/card1`), which is what avoids the multi-GPU framebuffer error entirely. Glamor is still loaded (so symbols resolve), but it runs off.

### 3. Isolate xrdp's Xorg from the system NVIDIA config

xrdp's Xorg otherwise reads the default config directory, which includes things like `/etc/X11/xorg.conf.d/20-nvidia.conf` that try to bind the NVIDIA GPU. Point xrdp at an empty config directory instead.

Create an empty drop-in directory:

```bash
sudo mkdir -p /etc/X11/xrdp/xorg.conf.d
sudo touch /etc/X11/xrdp/xorg.conf.d/dummy.conf
```

Then add `-configdir xrdp/xorg.conf.d` to the Xorg launch parameters in `/etc/xrdp/sesman.ini`. In the `[Xorg]` section, the parameters are a sequence of `param=` lines starting with `param=Xorg`. Add these two lines (order within the list after `param=Xorg` does not matter):

```ini
[Xorg]
param=Xorg
param=-configdir
param=xrdp/xorg.conf.d
param=-config
param=xrdp/xorg.conf
...
```

Note that `-config` (the main config file) and `-configdir` (the drop-in directory) are separate. The main `xrdp/xorg.conf` still loads, which is where the options from steps 1 and 2 live. The empty `-configdir` just stops the system-wide configs from being pulled in.

### Apply and restart

```bash
sudo systemctl restart xrdp
```

Reconnect from your RDP client. The XFCE desktop should paint immediately.

## What a successful start looks like

In the Xorg log you want to see Glamor init fail and fall back gracefully to software, rather than a fatal exit:

```
glamor init failed       (VMware 3D not enabled)
rdpScreenInit ...        software rendering
... virtual screen, pointer, and keyboard initialized
```

A clean manual test session under your user context should run in the background and terminate with exit code `0`.

## Automated install

If you would rather not hand-edit the files, run the script. It backs up both config files with a timestamp, applies all three changes idempotently, and is safe to re-run.

```bash
sudo ./fix-xrdp-xfce.sh
```

See [`fix-xrdp-xfce.sh`](./fix-xrdp-xfce.sh).

## Caveats

- This is for the case where Glamor / 3D acceleration is **not** available to the VM (typical for VMware SVGA without 3D, alongside an NVIDIA vGPU used for compute). It deliberately runs the RDP X server in software rendering. That is correct and fast enough for a desktop session; it is not trying to give you GPU-accelerated OpenGL inside the RDP session.
- The exact layout of the `[Xorg]` section in `sesman.ini` and the `Device` section in `xorg.conf` varies slightly between xrdp versions. The script makes reasonable assumptions and keeps timestamped backups; check the printed diff before reconnecting, and restore the backup if anything looks off.
- Tested on Ubuntu with xrdp + xorgxrdp and an XFCE4 desktop on an ESXi VM with VMware SVGA plus an NVIDIA vGPU profile.

## License

MIT. See [LICENSE](./LICENSE).
