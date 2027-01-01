# Docker Steam Headless (Wayland / Hyprland / CachyOS)

![Status](https://img.shields.io/badge/Status-Stable-green)
![OS](https://img.shields.io/badge/Base-CachyOS-cyan)
![Stack](https://img.shields.io/badge/Tech-Wayland%20%7C%20Hyprland%20%7C%20PipeWire-pink)
![Builder](https://img.shields.io/badge/Coded%20By-AI%20(LLM)-blueviolet)

# In a nutshell

This image does the following:

 1. Pass through a GPU to [CachyOS docker image](https://hub.docker.com/r/cachyos/cachyos-v3/tags) running a streamlined Wayland [Hyprland](https://github.com/hyprwm/Hyprland) session
 2. [Sunshine](https://github.com/LizardByte/Sunshine) game stream host transports visual and audio output to remote clients
 3. Scripts adapt the resolution of Hyprland session to the requested resolution by the streaming client
 4. Super low latency for Audio and Input
 5. Supports multiple concurrent Gamepad inputs, Keyboard, and Mouse
 6. Keyboard locale and layout can be adjusted on the fly
 7. Currently optimized for Steam
 8. Auxiliary tooling is included: Lutris (GOG, Flathub), Proton-GE
 9. Primarily designed to run inside an LXC / Docker environment on Proxmox
10. Integrated [file browser ](https://filebrowser.org/index.html)for directly fiddling with config files and data in the container
11. **Should also work on any Linux Docker Host - see requirements and limitations**

    

# Motivation

* **Enable multi-tenant use for GPUs without vGPU support (e.g., NVIDIA GeForce 3000 and newer)**
* To build a modern alternative to X11 and VNC-based headless streaming solutions
* Enable HDR streaming
* Single-purpose Design: Gaming
* Your GPU can be used for other purposes in parallel, such as machine learning and inference - it is not lost to a virtual machine or VFIO passthrough
* See how well vibe coding can deal with changing requirements and bleeding-edge stacks

## Requirements

* A dGPU or iGPU
* Linux host with a fairly recent Kernel
* Docker daemon
* Fake screen dongle - see Limitations for the reasons

### Limitations

**Display Dongle or a real display is required**

Given the current status of Hyprland and Wayland, a virtual screen does not work. Not even with black magic EDID injection

In the current state, a Dongle emulating a screen, or a real screen, must present proper EDID data. Screen or dongle control availability of possible client resolutions, refresh rates, or HDR. 

**No NVIDIA container toolkit**

Due to the design for use with LXC on Proxmox, the main branch of this image does not use the NVIDIA Container Toolkit, because passing host modules to a guest OS via a Docker container is a bit too prone to breakage (access rights, etc.). Instead, the GPU is directly attached to the Container. This *may* increase the attack surface, but it requires matching drivers on the host, guest, and Docker image. Since this image uses CachyOS, it may require manual driver updates on the host. It does for Proxmox.

I have created an *untested* branch with the NVIDIA container toolkit. This should work if you want to run this image without the complicated LXC dance on Proxmox.

**Privileged LXC**

During the design phase of this image, I worked in a privileged LXC. The setup may work in an unprivileged container, but it might be more involved regarding [UID and UID mapping](https://blog.pltc.me/proxmox-unprivileged-lxc-id-mapping/), since we require unhindered hardware access to the GPU and input devices. 

# Usage with Proxmox

## Motivation & Background

The main motivation is to pass through an NVIDIA GeForce 3000-class GPU to an LXC without exclusively binding it to a VM.

Since it is counter-indicated to run Docker, or any client-facing workload, on the host itself, a VM or LXC should be used.

Proxmox [advises against](https://pve.proxmox.com/pve-docs/pve-admin-guide.html#chapter_pct) using LXCs for Docker, but it actually works fine if your [setup allows for it](https://github.com/tteck/Proxmox/discussions/1245).

## Setup for Proxmox


1. Spin up a **privileged** LXC with a Linux guest of your choice. I use the latest provided Fedora template *Note*: This step may no longer be required once the [OCI image feature](https://raymii.org/s/tutorials/Finally_run_Docker_containers_natively_in_Proxmox_9.1.html) in Proxmox matures.
2. Install Docker daemon (untested with Podman) on the guest
3. Shut down LXC and manually adjust certain LXC config (`/etc/pve/lxc/xxx.conf`) aspects in an editor according to the following example:

```javascript
# the numbering of the devices is abriratry
# required for virtual input
dev1: /dev/uhid,gid=0,uid=0
# required for NVIDIA
dev2: /dev/nvidia-caps/nvidia-cap1
dev3: /dev/nvidia-caps/nvidia-cap2
# always required for virtual inputs
dev4: /dev/uinput,gid=0,uid=0
# have this match the device IDs of the GPU you want to use
# note: if you have both an iGPU and dGPU, the numbering may change with
# every reboot without manual intervention via module load order
dev5: /dev/dri/renderD128,gid=105,uid=0
dev6: /dev/dri/card1,gid=39,uid=0
features: fuse=1,nesting=1
# add mount points as needed
# I host nvidia drivers on the host and mount them into each LXC
mp2: /srv/drivers,mp=/mnt/drivers,mountoptions=discard
net0: name=eth0,bridge=vmbr0,ip=dhcp,type=veth
# required for proper docker functionality
tty: 2
# required
lxc.mount.entry: /dev/input dev/input none bind,optional,create=dir
lxc.mount.entry: /run/udev mnt/udev none bind,optional,create=dir
# nvidia specific
lxc.mount.entry: /dev/nvidia0 dev/nvidia0 none bind,optional,create=file
lxc.mount.entry: /dev/nvidiactl dev/nvidiactl none bind,optional,create=file
lxc.mount.entry: /dev/nvidia-modeset dev/nvidia-modeset none bind,optional,create=file
lxc.mount.entry: /dev/nvidia-uvm dev/nvidia-uvm none bind,optional,create=file
lxc.mount.entry: /dev/nvidia-uvm-tools dev/nvidia-uvm-tools none bind,optional,create=file
lxc.mount.entry: /dev/nvram dev/nvram none bind,optional,create=file
# required - ensure these ttys exist on your host
lxc.mount.entry: /dev/tty10 dev/tty8 none bind,optional,create=file
lxc.mount.entry: /dev/tty11 dev/tty0 none bind,optional,create=file
# /dev/tty
lxc.cgroup2.devices.allow: c 4:* rwm
# nvidia0, nvidiactl, nvidia-modeset
lxc.cgroup2.devices.allow: c 195:* rwm
# nvidia-uvm, nvidia-uvm-tools
lxc.cgroup2.devices.allow: c 510:* rwm
# uhid / uinput 
lxc.cgroup2.devices.allow: c 10:* rwm
# mice, keyboard etc
lxc.cgroup2.devices.allow: c 13:* rwm
# hidraw (needed by Steam Input for the emulated DualSense), nvidia-uvm and nvidia-caps get
# dynamic major numbers that can change after a kernel update, so allow all character devices.
# A privileged, unconfined LXC gains no real protection from a narrower list anyway.
lxc.cgroup2.devices.allow: c *:* rwm
# nvidia-caps
lxc.cgroup2.devices.allow: c 235:* rwm
# dev/dri
lxc.cgroup2.devices.allow: c 226:* rwm
# for unconfined privileged lxc
lxc.apparmor.profile: unconfined
lxc.cap.drop:
lxc.apparmor.raw: mount
```


1. Start LXC and, if required, install GPU drivers. See the limitations on using NVIDIA hardware with a Proxmox host. 
2. Adapt the provided [docker-compose.yml.repo](https://github.com/gymnae/docker-steam-headless-wayland/blob/hyprland/docker-compose.yml.repo) to your needs and rename it to docker-compose.yml

   
   1. You can build the image locally or pull it from Docker Hub
   2. Please see the commented sections and adapt to your needs
3. Spin up a container

### First-time usage

1. Open a Browser and connect to the Sunshine admin interface: `http:/IPOFYOURLXC:47990`
2. Change the default login and password as required
3. Open a Sunshine client, e.g., Moonlight, in the same network and try to connect to the Sunshine Server
4. Type in the provided connection code into Sunshine
5. You may need to adjust settings in Sunshine, but usually that is not required

### Client usage

* Set your desired resolution and refresh rate, as well as HDR on/off, in your Streaming client
* Select the Sunshine server
* When you change the resolution, refresh rate, or HDR, select "Quit" in your Streaming Client instead of “Connect”. This triggers a restart of the Hyprland session in your Docker container, thereby enabling the adaptation to your client's requirements. This is only needed if you change clients, e.g., Desktop to Steam Deck, or when you connect from a remote location via VPN.

### Optional: microphone for in-game voice (Linux clients, Steam Deck)

Moonlight and Sunshine don't transmit a microphone. The script `client/moonlight-mic` sends it next to the stream, with the PipeWire that SteamOS and current Linux desktops already have.

1. Set `CLIENT_MIC=1` in your `docker-compose.yml` and recreate the container. Without host networking, also publish UDP port 46000.
2. Copy [`client/moonlight-mic`](client/moonlight-mic) to the client, e.g. to your home folder, and make it executable (`chmod +x ~/moonlight-mic`).
3. Start Moonlight through it: `~/moonlight-mic IPOFYOURLXC`. It finds a native or Flatpak Moonlight.
   * **Steam Deck:** in desktop mode, add the script to Steam as a non-Steam game and enter the host's IP as its launch options. Then start it in Game Mode instead of Moonlight.

Games on the host see it as *Client Microphone*, which is the default input.

* **It sends the client's default microphone** for as long as Moonlight runs, and stops when Moonlight closes. Mute it on the client as usual.
* **Use a headset:** there is no echo cancellation.
* **Trusted networks only:** the audio is neither encrypted nor authenticated. Use a VPN outside your LAN.
* **Crackling on Wi-Fi?** Raise `CLIENT_MIC_LATENCY` (default 50 ms).
* `sendmsg() failed: Connection refused` on the client is harmless: no game is using the microphone at that moment.

### Access file browser

Since this image is not designed to expose the resulting container to the internet or to malicious local network users, there is minimal friction in using all components. Like the file browser.

* Open your browser and point it to `<http://IPOFYOURLXC:8080>` 
* No login required
* Console mode is also available


### GOG and Flatpak games with Lutris

Lutris installs games from GOG, Flathub and other sources, and starts from Steam like a game.

1. Mount your games folder in `docker-compose.yml` and set `GAMES_DIR` to its path *inside the container*, e.g. `/home/steam/external_library`. The `steam` user (uid 1000) must be able to write to it. Use a Linux filesystem: Flatpak and Wine are unreliable on NTFS or SMB.
2. Recreate the container (`docker compose up -d`).
3. In Steam, choose *Add a Game → Add a Non-Steam Game* and pick Lutris. Start it from your library.
4. In Lutris, turn on the GOG and Flathub sources in the preferences, and log in to GOG.
5. To start an installed game directly from Big Picture, right-click it in Lutris and create a Steam shortcut, then restart Steam.

* **Where things go:** Lutris games in `$GAMES_DIR/lutris`, Flatpak apps and runtimes in `$GAMES_DIR/flatpak`. Settings, logins and Flatpak saves (`~/.var/app`) stay in `/home/steam`. Without `GAMES_DIR`, games go to `/home/steam/Games`.
* **Your own folder wins:** `GAMES_DIR` only sets Lutris' default installation folder if none is set yet. Change it later in Lutris' preferences.
* **Existing Flatpaks** are never moved. If there are some already, the container log (`[Lutris]`) says which folder to move.
* **Downloads:** Lutris keeps downloading and installing after a stream ends; games started through it are closed. An HDR change restarts the whole session and does stop its downloads.

### Optional: DLSS Frame Generation on RTX 20 / 30 (experimental)

NVIDIA only offers DLSS Frame Generation (DLSS-G) on RTX 40 and newer. The community mod [dlssg_for_sm86](https://github.com/sdli1995/dlssg_for_sm86) runs it on RTX 30 and RTX 20 cards, in games that have a DLSS Frame Generation option (e.g. Cyberpunk 2077). Under Proton it also needs [dlssg-open](https://github.com/dniminenn/dlssg-open), which this image builds into an extra compatibility tool, **GE-Proton-dlssg**. RTX 40 / 50 cards don't need any of this.

1. Set `DLSSG_SM86=1` in your `docker-compose.yml` and restart the container. It downloads the mod in the background (about 150 MB, once per version) into `/home/steam/.local/share/dlssg-sm86`.
2. In Steam, open the game's *Properties → Compatibility*, force a compatibility tool and pick **GE-Proton… + DLSS-G (RTX 20/30)**. The name stays the same across image updates, so this choice survives them.
3. Start the game and turn on DLSS Frame Generation in its graphics settings.

Each time the game starts, the tool links the mod next to the game's binary (the folder holding `sl.interposer.dll`, or an Unreal Engine game's `*-Win64-Shipping.exe`) and sets the environment it needs. You don't set any launch options. Switching the game back to another Proton turns the mod off; the links it leaves in the game folder are then ignored.

* **Settings:** `/home/steam/.config/dlssg_sm86.ini` applies to all games and defaults to 2X frame generation (the mod's own default is 4X). A real `dlssg_sm86.ini` in a game's folder overrides it.
* **Pin a version:** `DLSSG_SM86_VERSION=0.4.3-bugfix2` instead of the latest release
* **Launch options, if needed:**
  * `DLSSG_SM86_PROXY=dbghelp %command%`: the mod loads as `winmm.dll` by default. Pick another name (`version`, `dbghelp`, `dinput8`) if another mod, e.g. REFramework, already uses it.
  * `DLSSG_SM86_DIR=bin/x64 %command%`: the folder of the game's binary, if it isn't found on its own
  * `DLSSG_SM86_OFF=1 %command%`: start without the mod
* **Something not working?** The tool's `[dlssg-launch]` messages and the download's `[DLSS-G]` messages are in the container log (`docker compose logs`). The mod logs to `dlssg_sm86/logs/` in the download folder; set `[Logging] Level=2` in the INI for more detail.
* **Single-player only:** never use it in online games with anti-cheat.

This is experimental: dlssg-open has been tested on a few games and GPUs. The image builds dlssg-open's two DLLs from source on every image build, on top of the newest GE-Proton and dxvk-nvapi. If that build fails, the image is published without GE-Proton-dlssg and the container logs a warning.

### Optional: NVIDIA Smooth Motion on RTX 30 (experimental)

Smooth Motion is frame generation in NVIDIA's driver: it doubles the frame rate of almost any game, without the game supporting frame generation. It works for every Proton game that draws through Vulkan (DX9–11 through DXVK, DX12 through VKD3D), not for native OpenGL games. NVIDIA only enables it on RTX 40 / 50; the community patcher [SmoothMotion_sm86_linux](https://github.com/Arny8/SmoothMotion_sm86_linux) unlocks it on RTX 30. The picture is worse than DLSS-G or a game's own FSR / XeSS frame generation, because the driver only sees finished frames, so prefer those where a game has them.

1. Set `SMOOTH_MOTION_SM86=1` in your `docker-compose.yml` and restart the container. At every start it patches a copy of the image's NVIDIA Smooth Motion library into `/home/steam/.local/share/nvpresent-sm86`; the driver itself is not changed.
2. In the game's *Properties → General → Launch Options*, enter `smooth-motion %command%`, with a normal Proton (not GE-Proton-dlssg: don't stack two frame generators).

On RTX 40 / 50, skip step 1: `smooth-motion %command%` turns on NVIDIA's own Smooth Motion.

* **Check:** the container log shows `[Smooth Motion]` at start and `[smooth-motion]` when a game starts. For the frame rate use Steam's FPS counter (*Settings → In Game*); MangoHud may show a black picture together with Smooth Motion.
* **Base frame rate:** it needs about 50–60 real fps to look good, and adds about one frame of input lag.
* **Known problems:** a game that changes its resolution or window mode can silently fall back to no frame generation; running out of video memory crashes the game. 32-bit games need `PROTON_USE_WOW64=1` as well.
* **Driver updates:** the patch finds its places in the driver by pattern. If a new driver in an image update changes them, the container logs a warning and Smooth Motion stays off until the patcher is updated (the image fetches its newest version on every build).
* **Anti-cheat:** single-player games only, to be safe.

## Non-Proxmox use

The steps for setting up  docker-compose.yml, accessing Sunshine, and using the file browser are the same as for Proxmox. Please see the doc above. You need to know the IP address of your Docker host and use that IP in your browser instead


