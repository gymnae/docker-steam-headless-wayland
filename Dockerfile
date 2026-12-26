# /Dockerfile

# --- Build stage: dlssg-open for the GE-Proton-dlssg compatibility tool (DLSS-G on RTX 20/30) ---
# Only the two DLLs it builds reach the final image. A failed build leaves /out empty, which skips the tool.
FROM cachyos/cachyos-v3:latest AS dlssg-build
RUN pacman -Syu --noconfirm --needed git make python meson ninja mingw-w64-gcc && \
    rm -rf /var/cache/pacman/pkg/* /var/lib/pacman/sync/*
COPY dlssg/build-dlssg-open.sh /usr/local/bin/build-dlssg-open.sh
RUN bash /usr/local/bin/build-dlssg-open.sh /out

FROM cachyos/cachyos-v3:latest

RUN printf "\n[lizardbyte-beta]\nSigLevel = Optional\nServer = https://github.com/LizardByte/pacman-repo/releases/download/beta\n" >> /etc/pacman.conf

# Skip docs, man pages and unused translations (keeps en/de) on every package install
RUN sed -i '/^\[options\]/a NoExtract = usr/share/doc/* usr/share/man/* usr/share/info/* usr/share/gtk-doc/* usr/share/help/*\nNoExtract = usr/share/locale/* !usr/share/locale/en* !usr/share/locale/de* !usr/share/locale/locale.alias' /etc/pacman.conf

# Docker's build sandbox can't give pacman's hooks their own network namespace, and pacman then skips them.
# Without the caches they generate (GSettings, MIME types, icons), GTK apps like Lutris crash at startup.
RUN sed -i '/^\[options\]/a DisableSandboxNetwork' /etc/pacman.conf

# 1. Install Core & Universal Gaming Packages
RUN pacman -Syu --noconfirm && \
    pacman -S --noconfirm \
    # Core Tools
    sudo vim openssh curl tar git paru \
    # Graphics (Universal)
    gamescope \
    xorg-xwayland \
    mesa-utils \
    mesa \
    lib32-mesa \
    vulkan-tools \
    # hyprland
    hyprland \
    xdg-desktop-portal-hyprland \
    polkit \
    egl-wayland \
    vulkan-icd-loader \
    libglvnd \
   # standalone wine & lutris
    wine-cachyos \
    lutris \
    # For Lutris: Flathub games, Windows games through Proton, GOG installers
    flatpak \
    umu-launcher \
    innoextract \
    # Radeon
    vulkan-radeon \
    lib32-vulkan-radeon \
    # --- Intel Support  ---
    vulkan-intel \
    lib32-vulkan-intel \
    intel-media-driver \
    libva-intel-driver \
    # --- Nvidia Support ---
    nvidia-utils \
    lib32-nvidia-utils \
    libva-nvidia-driver \
    # Gaming Stack
    steam \
    ffmpeg \
    lizardbyte-beta/sunshine-git \
    proton-cachyos \
    mangohud \
    protontricks \
    cachyos-v3/lib32-zlib-ng-compat \
    # Audio
    rtkit \
    pipewire pipewire-pulse wireplumber \
    lib32-pipewire lib32-libpulse lib32-alsa-plugins \
    # Input
    seatd \
    libinput \
    libinput-tools \
    # 'pacman -Scc --noconfirm' answers "No" to the cache prompt, so delete explicitly
    && rm -rf /var/cache/pacman/pkg/* /var/lib/pacman/sync/* \
    # Fail the build if the hooks were skipped again
    && test -s /usr/share/glib-2.0/schemas/gschemas.compiled \
    && test -s /usr/share/mime/mime.cache

# 2. Install Game Device Rules
RUN git clone https://codeberg.org/fabiscafe/game-devices-udev.git /tmp/gdu && \
    cp /tmp/gdu/src/*.rules /etc/udev/rules.d/ && \
    rm -rf /tmp/gdu

# 3. Install Proton-GE, plus GE-Proton-dlssg made from it. Both must happen in this one step:
#    GE-Proton-dlssg is a hard-linked copy, which only costs no space within the same layer.
COPY --from=dlssg-build /out/ /opt/dlssg-open/
COPY dlssg/ /opt/dlssg/
RUN mkdir -p /usr/share/steam/compatibilitytools.d/ && \
    curl -s https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases/latest \
    | grep -o 'https://[^"]*\.tar\.gz' | grep -v 'aarch64' | head -n 1 \
    | xargs curl -L -o /tmp/proton-ge.tar.gz && \
    tar -xf /tmp/proton-ge.tar.gz -C /usr/share/steam/compatibilitytools.d/ && \
    rm /tmp/proton-ge.tar.gz && \
    bash /opt/dlssg/make-proton-variant.sh "$(ls -d /usr/share/steam/compatibilitytools.d/GE-Proton[0-9]* | head -n 1)" \
        /opt/dlssg-open /opt/dlssg/dlssg-launch
    
# 4. Setup User 'steam'
# CRITICAL: 'render' group is included here. Do not remove it.
RUN useradd -m -G wheel,audio,video,input,storage,render -s /bin/bash steam && \
    echo "steam ALL=(ALL) NOPASSWD: ALL" >> /etc/sudoers && \
    mkdir -p /home/steam/.config/sunshine /home/steam/.steam/root/compatibilitytools.d && \
    chown -R steam:steam /home/steam && \
    setcap 'cap_sys_admin,cap_net_admin+p' $(readlink -f /usr/bin/sunshine) && \
    setcap 'cap_sys_nice+eip' $(readlink -f /usr/bin/gamescope)

# --- Install File Browser ---
RUN curl -fsSL https://raw.githubusercontent.com/filebrowser/get/master/get.sh | bash && \
    setcap 'cap_net_bind_service=+ep' /usr/local/bin/filebrowser

# 6. Inject Scripts
COPY scripts/ /usr/local/bin/scripts/
RUN chmod +x /usr/local/bin/scripts/*.sh

# NVIDIA Smooth Motion on RTX 30: the patcher is fetched here (newest version on every build),
# the driver is patched at container start by init_smooth_motion.sh. A failed clone only logs a warning there.
COPY smooth-motion/smooth-motion /usr/local/bin/smooth-motion
RUN chmod +x /usr/local/bin/smooth-motion && \
    if git clone -q --depth 1 https://github.com/Arny8/SmoothMotion_sm86_linux.git /opt/smooth-motion-sm86; then \
        git -C /opt/smooth-motion-sm86 rev-parse --short HEAD > /opt/smooth-motion-sm86/COMMIT && \
        rm -rf /opt/smooth-motion-sm86/.git; \
    else \
        echo "WARNING: could not fetch the Smooth Motion patcher"; rm -rf /opt/smooth-motion-sm86; \
    fi

# We overwrite entrypoint with your modified version
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh


RUN echo "en_US.UTF-8 UTF-8" > /etc/locale.gen && \
    echo "de_DE.UTF-8 UTF-8" >> /etc/locale.gen && \
    locale-gen

# 2. Set System-wide Locale ENV
ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

ENV XDG_RUNTIME_DIR=/run/user/1000 \
    PULSE_SERVER=unix:/run/user/1000/pulse/native \
    MOZ_ENABLE_WAYLAND=1 \
    QT_QPA_PLATFORM=wayland
  #  NVIDIA_VISIBLE_DEVICES=all \
  #  NVIDIA_DRIVER_CAPABILITIES=all
  
USER root

WORKDIR /home/steam

ENTRYPOINT ["/entrypoint.sh"]
