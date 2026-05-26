#!/bin/bash

# =====================================================
# BOOTUX - Crear USB booteable Windows desde Linux
# Descarga automáticamente UEFI:NTFS desde GitHub
# Uso:
#   sudo ./bootux.sh /ruta/windows.iso
# =====================================================

set -e

ISO_PATH="$1"
WORKDIR="$(pwd)"
CACHE_DIR="$WORKDIR/cache"
UEFI_DIR="$CACHE_DIR/UEFI-NTFS"
EFI_BOOT="$UEFI_DIR/EFI/BOOT"
BOOT_FILE="$EFI_BOOT/BOOTX64.EFI"

# ----------------------------
# Validaciones iniciales
# ----------------------------
if [ "$EUID" -ne 0 ]; then
    echo "❌ Ejecuta como root:"
    echo "sudo ./bootux.sh /ruta/windows.iso"
    exit 1
fi

if [ -z "$ISO_PATH" ]; then
    echo "❌ Debes pasar la ISO"
    echo "Uso: sudo ./bootux.sh /ruta/windows.iso"
    exit 1
fi

if [ ! -f "$ISO_PATH" ]; then
    echo "❌ ISO no encontrada: $ISO_PATH"
    exit 1
fi

# ----------------------------
# Dependencias
# ----------------------------
for cmd in curl lsblk parted mkfs.ntfs mkfs.fat mount umount wipefs unzip; do
    if ! command -v $cmd >/dev/null 2>&1; then
        echo "❌ Falta dependencia: $cmd"
        exit 1
    fi
done

# ----------------------------
# Descargar UEFI:NTFS si no existe
# ----------------------------
download_uefi_ntfs() {
    mkdir -p "$CACHE_DIR"
    mkdir -p "$EFI_BOOT"

    if [ -f "$BOOT_FILE" ]; then
        echo "✅ UEFI:NTFS ya existe"
        return
    fi

    echo "⬇️ Descargando UEFI:NTFS oficial..."

    TMPZIP="/tmp/uefi-ntfs.zip"

    curl -L \
    https://github.com/pbatard/uefi-ntfs/releases/latest/download/uefi-ntfs.img \
    -o "$TMPZIP" || true

    # Intento alternativo si no existe img
    if [ ! -s "$TMPZIP" ]; then
        curl -L \
        https://github.com/pbatard/uefi-ntfs/releases/latest/download/bootx64.efi \
        -o "$BOOT_FILE"
    else
        echo "⚠️ Descargada imagen, pero se requiere extraer manualmente."
        echo "Usando fallback..."
        curl -L \
        https://github.com/pbatard/uefi-ntfs/releases/latest/download/bootx64.efi \
        -o "$BOOT_FILE"
    fi

    if [ ! -f "$BOOT_FILE" ]; then
        echo "❌ No se pudo descargar BOOTX64.EFI"
        exit 1
    fi

    echo "✅ UEFI:NTFS listo"
}

# ----------------------------
# Barra progreso
# ----------------------------
draw_bar() {
    percent=$1
    done=$((percent / 5))
    left=$((20 - done))

    bar="["
    for ((i=0;i<done;i++)); do bar+="#"; done
    for ((i=0;i<left;i++)); do bar+="-"; done
    bar+=" $percent%]"

    echo -ne "\r$bar"
}

# ----------------------------
# Selección USB
# ----------------------------
select_usb() {
    echo "🔍 Detectando dispositivos USB..."

    mapfile -t DEVICES < <(lsblk -d -o NAME,SIZE,TRAN,MODEL | grep usb)

    if [ ${#DEVICES[@]} -eq 0 ]; then
        echo "❌ No hay USB conectadas"
        exit 1
    fi

    echo ""

    for i in "${!DEVICES[@]}"; do
        echo "[$((i+1))] ${DEVICES[$i]}"
    done

    echo ""
    read -p "Selecciona USB: " CHOICE

    IDX=$((CHOICE-1))

    if [ -z "${DEVICES[$IDX]}" ]; then
        echo "❌ Opción inválida"
        exit 1
    fi

    DEVICE_NAME=$(echo "${DEVICES[$IDX]}" | awk '{print $1}')
    TARGET="/dev/$DEVICE_NAME"

    echo ""
    echo "⚠️ Se borrará TODO en $TARGET"
    read -p "Continuar? (y/n): " CONF

    if [ "$CONF" != "y" ]; then
        echo "Cancelado"
        exit 0
    fi
}

# ----------------------------
# Crear particiones
# ----------------------------
prepare_usb() {
    echo "🧹 Limpiando USB..."

    umount ${TARGET}* >/dev/null 2>&1 || true
    wipefs -a "$TARGET"

    parted -s "$TARGET" mklabel gpt
    parted -s "$TARGET" mkpart primary fat32 1MiB 11MiB
    parted -s "$TARGET" mkpart primary ntfs 11MiB 100%

    sleep 2

    FAT="${TARGET}1"
    NTFS="${TARGET}2"

    mkfs.fat -F32 "$FAT"
    mkfs.ntfs -f -L bootux "$NTFS"
}

# ----------------------------
# Montajes
# ----------------------------
mount_all() {
    mkdir -p /mnt/bootux_iso
    mkdir -p /mnt/bootux_ntfs
    mkdir -p /mnt/bootux_fat

    mount -o loop "$ISO_PATH" /mnt/bootux_iso
    mount "$NTFS" /mnt/bootux_ntfs
    mount "$FAT" /mnt/bootux_fat
}

# ----------------------------
# Copiar ISO con barra
# ----------------------------
copy_iso() {
    echo "📂 Copiando archivos Windows..."

    mapfile -t FILES < <(find /mnt/bootux_iso -type f)

    TOTAL=${#FILES[@]}
    COUNT=0

    for file in "${FILES[@]}"; do
        rel="${file#/mnt/bootux_iso/}"
        mkdir -p "/mnt/bootux_ntfs/$(dirname "$rel")"
        cp "$file" "/mnt/bootux_ntfs/$rel"

        COUNT=$((COUNT+1))
        PERCENT=$((COUNT*100/TOTAL))
        draw_bar "$PERCENT"
    done

    echo ""
}

# ----------------------------
# Copiar EFI
# ----------------------------
copy_efi() {
    echo "📂 Copiando UEFI:NTFS..."

    mkdir -p /mnt/bootux_fat/EFI/BOOT
    cp "$BOOT_FILE" /mnt/bootux_fat/EFI/BOOT/BOOTX64.EFI
}

# ----------------------------
# Limpiar
# ----------------------------
cleanup() {
    sync
    umount /mnt/bootux_iso >/dev/null 2>&1 || true
    umount /mnt/bootux_ntfs >/dev/null 2>&1 || true
    umount /mnt/bootux_fat >/dev/null 2>&1 || true
    rm -rf /mnt/bootux_iso /mnt/bootux_ntfs /mnt/bootux_fat
}

# =====================================================
# EJECUCIÓN
# =====================================================

download_uefi_ntfs
select_usb
prepare_usb
mount_all
copy_iso
copy_efi
cleanup

echo ""
echo "✅ USB booteable creada correctamente"
echo "💽 Etiqueta NTFS: bootux"
echo "🚀 Lista para instalar Windows"
