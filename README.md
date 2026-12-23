# ob-build-docker

Create an OpenBMC build environment that runs in Docker.

## Quick Start: Build OpenBMC

### 1. Install Docker

Install Docker Engine on the Linux host and ensure that the current user can run Docker:

```bash
docker info
```

This tool requires access to the local Docker Unix socket. Do not run it as the root user.

For instructions on installing Docker and configuring non-root access, see:

- <https://docs.docker.com/engine/install/>
- <https://docs.docker.com/engine/install/linux-postinstall/>

### 2. Download This Tool

```bash
mkdir my_project
git clone https://github.com/Styda/ob-build-docker.git
```

### 3. Download the OpenBMC Source Code

```bash
git clone --single-branch --branch=2.14.0 https://github.com/openbmc/openbmc.git source
```

### 4. Configure the Source and Cache Directories

Edit `ob-build-docker/config.conf`:

```ini
# OpenBMC source directory
SOURCE_DIR="../source"

# BitBake download cache directory
DOWNLOADS_DIR="../downloads"

# BitBake sstate cache directory
SSTATE_DIR="../sstate-cache"

# Whether to mount ~/.git-credentials from the host
MOUNT_GIT_CREDENTIALS="no"
```

The source directory must exist before the container is started.   
Copy your download and sstate cache directories to my_project folder, otherwise they will be created automatically.

### 5. Build the Container Image

```bash
cd ob-build-docker
./ob-build-docker build
```

The image is named `ob-build-docker:latest`.

### 6. Start the Build Container

```bash
./ob-build-docker start
```

After the container starts, you will enter the `$HOME/obmc` directory inside the container.

### 7. Configure the BitBake Caches

Set up the build environment inside the container:

```bash
. setup <machine name>
```

Ensure that `conf/local.conf` in the current build directory uses the fixed cache paths inside the container:

```conf
DL_DIR = "/home/builder/downloads"
SSTATE_DIR = "/home/builder/sstate-cache"
```

Host paths should be configured only in `config.conf`; do not use host paths in `local.conf`.

### 8. Build the OpenBMC Image

Still inside the container, run:

```bash
bitbake obmc-phosphor-image
```

## Open an Additional Shell

While the build container is running, run the following command from another host terminal:

```bash
./ob-build-docker shell
```

The additional shell starts in `$HOME/obmc`, but it does not inherit another shell's current directory, environment variables, or loaded build environment.   
Exiting the additional shell does not stop the build container. When the main shell exits, the container stops and is automatically removed.   
Because the container name is fixed, only one build container can run at a time.  

## Default Mounts

| Host path setting | Container path | Mode |
| --- | --- | --- |
| `SOURCE_DIR` | `$HOME/obmc` | Read-write |
| `DOWNLOADS_DIR` | `$HOME/downloads` | Read-write |
| `SSTATE_DIR` | `$HOME/sstate-cache` | Read-write |

If `~/.gitconfig` exists on the host, it is mounted read-only inside the container.  
To also mount `~/.git-credentials`, set `MOUNT_GIT_CREDENTIALS` to `"yes"` in `config.conf`.

## View Help

```bash
./ob-build-docker help
```

