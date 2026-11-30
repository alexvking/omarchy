# Fix NVMe suspend issues on MacBook models
# This prevents NVMe drives from failing to wake from sleep properly
MACBOOK_MODEL=$(cat /sys/class/dmi/id/product_name 2>/dev/null || true)

if [[ $MACBOOK_MODEL =~ MacBook(8,1|9,1|10,1)|MacBookPro13,[123]|MacBookPro14,[123] ]]; then
  echo "Detected MacBook model: $MACBOOK_MODEL"

  # Disable D3cold on Apple NVMe controllers (vendor 106b, PCI class 0x010802)
  # and Broadcom BCM4350 Wi-Fi (14e4:43a3) via udev instead of a hardcoded PCI
  # address service, and prevent Broadcom ARPT wakeups from spuriously waking
  # the closed lid.
  echo "Applying MacBook NVMe and Broadcom Wi-Fi suspend udev rules..."
  sudo mkdir -p /etc/udev/rules.d
  sudo tee /etc/udev/rules.d/99-omarchy-macbook-sleep.rules >/dev/null <<'EOF'
# Apple NVMe controllers (S3E/S3X across MacBook 8,1-10,1 and MacBookPro 13,x-14,x)
ACTION=="add|change", SUBSYSTEM=="pci", ATTR{vendor}=="0x106b", ATTR{class}=="0x010802", ATTR{d3cold_allowed}="0"
# Broadcom BCM4350 Wi-Fi (14e4:43a3): prevent unrecoverable D3cold MMIO 0xffffffff on s2idle resume
ACTION=="add|change", SUBSYSTEM=="pci", ATTR{vendor}=="0x14e4", ATTR{device}=="0x43a3", ATTR{d3cold_allowed}="0", ATTR{power/wakeup}="disabled"
EOF

  # Reload brcmfmac across suspend without unloading cfg80211: modprobe -r
  # removes cfg80211 too, which assigns nl80211 a new genetlink family ID on
  # reload and wedges wpa_supplicant until reboot.
  if omarchy-hw-pci 14e4:43a3; then
    echo "Installing BCM4350 suspend/resume hook (preserving cfg80211)..."
    sudo mkdir -p /usr/lib/systemd/system-sleep
    sudo tee /usr/lib/systemd/system-sleep/omarchy-macbook-brcmfmac >/dev/null <<'EOF'
#!/usr/bin/env bash
set -u

for dev in /sys/bus/pci/devices/*; do
  [[ -r "$dev/vendor" && -r "$dev/device" ]] || continue
  if [[ $(<"$dev/vendor") == "0x14e4" && $(<"$dev/device") == "0x43a3" ]]; then
    [[ -w "$dev/d3cold_allowed" ]] && echo 0 >"$dev/d3cold_allowed" 2>/dev/null || true
    [[ -w "$dev/power/wakeup" ]] && echo disabled >"$dev/power/wakeup" 2>/dev/null || true
    parent="$(dirname "$(readlink -f "$dev")")"
    [[ -w "$parent/d3cold_allowed" ]] && echo 0 >"$parent/d3cold_allowed" 2>/dev/null || true
  fi
done

case "${1:-}" in
  pre)
    rmmod brcmfmac_wcc 2>/dev/null || true
    rmmod brcmfmac 2>/dev/null || true
    ;;
  post)
    modprobe brcmfmac 2>/dev/null || true
    ;;
esac
EOF
    sudo chmod 0755 /usr/lib/systemd/system-sleep/omarchy-macbook-brcmfmac
  fi
fi
