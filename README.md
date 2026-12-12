# Mirror Status
- GitHub: https://github.com/BENDER35/echo-vm-build
- GitLab: https://gitlab.com/BENDER_5000/echo-vm-build

This project is mirrored between GitHub and GitLab for backup and accessibility.


Build scripts for creating ParrotOS virtual machine images (OVA, VDI, VMDK, UTM and QCOW2).

## Table of Contents

- [Introduction](#introduction)
- [How It Works](#how-it-works)
- [Project Structure](#project-structure)
- [Requirements](#requirements)
- [Build Examples](#build-examples)
- [Options](#options)
- [Output Formats](#output-formats)
- [Configuration](#configuration)
- [Docker Usage](#docker-usage)
- [CI/CD Pipeline](#cicd-pipeline)
- [Default VM Credentials](#default-vm-credentials)
- [Contributing](#contributing)
- [License](#license)

## Introduction

This repository contains all the scripts to build full ParrotOS **virtual machine images**. The scripts automate the entire process: from bootstrapping a minimal Parrot system to installing desktop environments and security tools, to producing ready-to-use disk images in multiple formats.

## How It Works

The qcow2 image is the basis for all other formats, so it is always created first and reused for conversions.

The build pipeline follows these steps:

1. **Bootstrap**: A minimal ParrotOS system is created using `debootstrap`, which pulls packages from the Parrot mirror and sets up a base chroot environment.
2. **Edition Configuration**: The chroot is configured according to the selected edition:
   - **Home**: Installs the desktop environment, system utilities, drivers for virtualized environments, privacy tools, and development packages.
   - **Security**: Copies the Home Edition as a base, then layers security and penetration testing tools on top.
3. **Image Creation**: A raw **qcow2** disk image is created and partitioned. Depending on the selected boot mode, it uses either **UEFI** (EFI + btrfs with `@` and `@home` subvolumes) or **Legacy BIOS**. GRUB is installed and the image is converted to qcow2.
4. **Format Conversion**: The **qcow2** image is converted to additional formats as requested (**vmdk**, **vdi**, **ova**, **utm**).
5. **Compression**: Final images are compressed with `xz` for distribution (can be disabled).
6. **Logging**: All build activities and errors are logged to the console and saved to a log file for debugging.

Both VM editions install `parrot-menu` and `parrot-menu-security`, so launchers
for tools that are not installed are available on demand in Home as well as
Security. Only Security installs `parrot-tools-full`; the menu preset does not
install or remove tools. Installed tools retain their launchers in both editions.

## Project Structure

```text
echo-vm-build/
├── build.sh                
├── settings/
│   └── config.sh            # Default configuration values
├── scripts/
│   ├── builders/            # Image format specific scripts
│   │   ├── ova.sh
│   │   ├── qcow2.sh
│   │   ├── utm.sh
│   │   ├── utm/config.sh     # UTM plist generation
│   │   └── vmdk.sh              # Handles both vmdk and vdi conversions
│   ├── include/             # Shared variables for build scripts
│   │   ├── build_vars.sh
│   │   └── image_vars.sh
│   ├── bootstrap.sh        
│   ├── cleanup.sh           # Cleanup procedures and unmounting
│   ├── create_image.sh      # Core image orchestration logic
│   ├── mount_utils.sh       # Mount/unmount helpers for chroot
│   ├── architecture.sh      # Cross-architecture execution and binfmt setup
│   ├── check_dependencies.sh
│   ├── check_command.sh     
│   ├── compress.sh         
│   ├── logging.sh          
│   └── exit_handler.sh      
├── editions/
│   ├── home.sh              
│   └── security.sh          
├── assets/
│   ├── image_creation_process.png
│   ├── logo.png
│   └── utm/Parrot.png
├── Dockerfile               
├── docker-compose.yml        
├── .gitlab-ci.yml           
├── rclone.conf              
├── LICENSE                  
└── .gitignore
```

## Requirements

### Native (GNU/Linux)

A Debian-based system (Debian, ParrotOS, Ubuntu, etc...) with the following packages installed:

```bash
sudo apt update && sudo apt install -y \
    debootstrap \
    rsync \
    qemu-utils \
    btrfs-progs \
    xz-utils \
    fdisk \
    dosfstools \
    uuid-runtime \
    kpartx \
    parted \
    kmod \
    lsof \
    util-linux \
    coreutils \
    tar
```

For **OVA** format, [VirtualBox](https://www.virtualbox.org/) is also required (`VBoxManage` must be available in `$PATH`).

For cross-architecture builds, such as **arm64** images on an amd64 worker, you also need:

```bash
sudo apt install -y qemu-user-static binfmt-support arch-test
```

Before building, the script checks target execution inside an empty chroot. If
emulation is unavailable, it mounts `binfmt_misc` and registers only the required
QEMU interpreter using the packaged definition, then repeats the check. The `F`
flag keeps the interpreter available inside chroots without copying it into images.

Cross-builds require a Linux kernel with `binfmt_misc` support and a privileged
container, or a worker with emulation already configured. Existing working
handlers are reused; disabled or incompatible handlers must be repaired on the
worker host. The script never resets other registrations or unregisters handlers
at exit, since they may be shared with other jobs. Native builds do not need QEMU
user-mode emulation or `arch-test`.

> **Important**: The build script must be run as **root** (it uses `chroot`, `mount`, `losetup`, etc...).

### Docker (macOS)

For non-Linux systems, please use Docker. See [Docker Usage](#docker-usage) below.

## Build Examples

```bash
# Build a Home Edition qcow2 + vmdk for amd64 with GNOME
sudo ./build.sh --version 7.5 --editions home --variant gnome --archs amd64 --formats qcow2,vmdk

# Build a Security Edition with Legacy BIOS
sudo ./build.sh -e security -a amd64 -f qcow2 --bios

# Build a Security Edition OVA for amd64 with KDE
sudo ./build.sh -v 7.5 -e security -a amd64 -f ova -d kde

# Build both editions for arm64 in all formats
sudo ./build.sh -e home,security -a arm64 -f qcow2,vmdk,vdi,utm -d xfce
```

## Options

| Option | Description | Default |
|---|---|---|
| `-h`, `--help` | Show help message | — |
| `-v`, `--version VERSION` | ParrotOS version | `7.5` |
| `-c`, `--codename CODENAME` | Release codename | `echo` |
| `-e`, `--editions EDITIONS` | Comma-separated editions: `home`, `security` | `home,security` |
| `-d`, `--variant VARIANT` | Desktop environment: `xfce`, `mate`, `gnome`, `kde` | `xfce,mate,gnome,kde` |
| `-a`, `--archs ARCHS` | Architectures: `amd64`, `arm64` | `amd64,arm64` |
| `-f`, `--formats FORMATS` | Image formats: `qcow2`, `vmdk`, `vdi`, `ova`, `utm` | `qcow2` |
| `-s`, `--size SIZE` | Disk image size | `64G` |
| `-o`, `--output DIR` | Output directory for final images | `images` |
| `-w`, `--workdir DIR` | Workspace directory for chroots | current dir |
| `--compress` | Compress final images with xz | disabled |
| `-n`, `--no-compress` | Disable xz compression, overriding config or `--compress` | — |
| `--bios` | Use Legacy BIOS instead of UEFI | *(UEFI by default)* |

## Output Formats

| Format | Description | Use Case |
|---|---|---|
| **qcow2** | QEMU Copy-On-Write v2. Sparse, supports snapshots. | QEMU/KVM, Proxmox, libvirt |
| **vmdk** | Virtual Machine Disk. VMware's native format. | VMware Workstation, ESXi, Fusion |
| **vdi** | VirtualBox Disk Image. Oracle VirtualBox native format. | VirtualBox |
| **ova** | Open Virtual Appliance. Portable VM package (vmdk + VM metadata). Requires VirtualBox for creation. | VirtualBox, VMware (import) |
| **utm** | UTM package for macOS. Contains a qcow2 disk, QEMU plist config and custom Parrot icon, packaged as `.utm.tar.gz`. | [UTM](https://mac.getutm.app/) on macOS |

> **Note**: All formats except `qcow2` are derived from it. The build system will automatically create the qcow2 first if needed.

## Configuration

Default values can be adjusted in [`settings/config.sh`](./settings/config.sh):

```bash
VERSION="7.5"                          # ParrotOS version
CODENAME="echo"                        # Release codename
DEFAULT_MIRROR="deb.parrot.sh/parrot"   # APT mirror when MIRROR is unset
DEFAULT_EDITIONS=("home" "security")   # Available editions
DEFAULT_ARCHS=("amd64" "arm64")        # Available architectures
DEFAULT_VARIANTS=("xfce" "mate" "gnome" "kde")  # Available DEs
DEFAULT_IMAGE_SIZE="64G"               # Default disk size
COMPRESS=false                         # xz compression is disabled by default
OUTPUT_DIR="images"                    # Output directory
LOG_FILE="build.log"                   # File for logs and errors
DEFAULT_BOOT_MODE="uefi"               # Default boot mode (uefi/bios)
```

## Docker Usage

### Build the Docker image

```bash
docker build -t echo-vm .
```

### Run with Docker

```bash
# Build a Home Edition OVA with MATE
docker run --rm --privileged \
    -v "$(pwd)/images":/echo/images \
    echo-vm \
    -e home -d mate -a amd64 -f ova -s 32G
```

> **Important**: The `--privileged` flag is required because the build process uses `losetup`, `mount`, `chroot`, and other operations that need elevated kernel access.

### Run with Docker Compose

Edit `docker-compose.yml` to set the output volume path, then:

```bash
docker compose up home-amd64
```

Example `docker-compose.yml`:

```yaml
services:
  home-amd64:
    image: echo-vm
    privileged: true
    volumes:
      - ./images:/echo/images
    command: ["-e", "home", "-a", "amd64", "-f", "qcow2", "-s", "32G"]
```

## CI/CD Pipeline

The project includes a [`.gitlab-ci.yml`](./.gitlab-ci.yml) pipeline that automates the build process on GitLab CI. The pipeline:

1. **Stages**: `home` → `security` (Security depends on Home being built first).
2. **Environment**: Runs on a `parrotsec/core` Docker image with privileged Linux runners. The `docker-privileged` tag must select a runner actually configured with `privileged = true`; the tag alone does not grant privileges. Cross-build emulation is prepared before bootstrap.
3. **Build matrix**: Home and Security editions use `kde`, with `amd64` for qcow2, vmdk, vdi and ova, and `arm64` for UTM on Apple Silicon.
4. **Artifact upload**: Final images are uploaded to an S3-compatible bucket via `rclone`.
5. **Versioning**: The pipeline uses a `VERSION` variable (defaulted to `7.5`) that can be overridden in the GitLab CI/CD settings or when running a manual pipeline.

Build jobs set `MIRROR` to `bunny.deb.parrot.sh/parrot` for bootstrap and APT downloads. Override it in GitLab CI/CD or for a manual pipeline using an HTTPS mirror's host and path without `https://`. The override does not change `echo-security` or the default mirror in the generated images.

### Pipeline flow

```
home-{amd64-kde-{qcow2,ova,vmdk,vdi},arm64-kde-utm} (parallel jobs)
    -> security-{amd64-kde-{qcow2,ova,vmdk,vdi},arm64-kde-utm} (parallel jobs)
```

## Default VM Credentials

All generated VMs are pre-configured with the following credentials:

| Field | Value |
|---|---|
| **Username** | `user` |
| **Password** | `parrot` |

- The user has **passwordless sudo** access.
- **Autologin** is enabled by default.
- A `password.txt` file is placed on the Desktop as a reminder.

## Contributing

1. Fork the repository.
2. Create a feature branch: `git checkout -b feature/my-feature`.
3. Commit your changes following [Conventional Commits](https://www.conventionalcommits.org/).
4. Push and open a Merge Request.

## License

This project is licensed under the **GNU General Public License v3.0**. See [LICENSE](./LICENSE) for details.


## Uso en Windows

- **WSL2 (recomendado):** `wsl --install`, después abre Ubuntu y ejecuta los scripts `.sh` como en Linux.
- **PowerShell nativo:** los scripts de espejo tienen versión `.ps1` en `scripts/`:

```powershell
$env:GITLAB_TOKEN = "tu-token-de-gitlab"
.\scripts\mirror-to-gitlab.ps1
$env:GH_TOKEN = "tu-token-de-github"
.\scripts\mirror-to-github.ps1
```

- Si el script principal solo existe en Bash, ejecútalo desde WSL o Git Bash.


## Uso en Android

- **Termux (recomendado):** instala Termux desde F-Droid y ejecuta `pkg update && pkg install git openssh`; después clona el repositorio con `git clone <url>`.
- **Scripts de espejo para Termux:** están en `scripts/` con el sufijo `.termux.sh`:

```bash
export GITLAB_TOKEN="tu-token-de-gitlab"
./scripts/mirror-to-gitlab.termux.sh
export GH_TOKEN="tu-token-de-github"
./scripts/mirror-to-github.termux.sh
```

- Los scripts `.sh` originales también funcionan en Termux. Si alguna herramienta requiere escritorio, usa `proot-distro install ubuntu`.


## Versión Windows (.NET)

El espejo también está implementado en C#/.NET 10 en `dotnet/MirrorNet`:

```powershell
cd dotnet\MirrorNet
dotnet publish -c Release -r win-x64 --self-contained false
$env:GITLAB_TOKEN = "tu-token-de-gitlab"
.\bin\Release\net10.0\win-x64\publish\MirrorNet.exe --to=gitlab
$env:GH_TOKEN = "tu-token-de-github"
.\bin\Release\net10.0\win-x64\publish\MirrorNet.exe --to=github
```

Los repositorios de destino ya vienen configurados en `mirror.json`; también puedes indicarlos con `--repo=owner/name.git`.

<!-- PLATAFORMAS:INICIO -->
## Plataformas: Windows · Android (APK) · Termux y espejo GitHub <-> GitLab

| Plataforma | Versión en este repo | Uso |
|---|---|---|
| Linux | Programa principal del repo (`build.sh`) | Ejecuta el programa como indica el README principal |
| Windows | `windows/echo-vm-build.cmd` / `windows/echo-vm-build.ps1` | `powershell -ExecutionPolicy Bypass -File windows\echo-vm-build.ps1 --list` · `windows\echo-vm-build.cmd` |
| Android (APK) | `android/echo-vm-build.apk` (WebView + puente a Termux) | Instala el APK y pulsa «Ejecutar en Termux» (requiere Termux de F-Droid) |
| Termux | `termux/echo-vm-build.sh` | `bash termux/echo-vm-build.sh --install` · `bash termux/echo-vm-build.sh --list` · `bash termux/echo-vm-build.sh --run 1` |

- **Espejo bidireccional automático:** GitHub: https://github.com/BENDER35/echo-vm-build · GitLab: https://gitlab.com/BENDER_5000/echo-vm-build
- GitLab → GitHub: *push mirror* nativo de GitLab (Settings → Repository → Mirroring) + respaldo `mirror-pull-gitlab.yml`.
- GitHub → GitLab: workflow `mirror-to-gitlab.yml` + `scripts/mirror.sh --to gitlab` (sin `--force`; si diverge, avisa).
- Verificar sin escribir: `bash scripts/mirror.sh --to gitlab --verify` y `bash scripts/mirror.sh --to github --verify`.
- Detalle completo y comandos de compilación: [`PLATAFORMAS.md`](PLATAFORMAS.md).
<!-- PLATAFORMAS:FIN -->
