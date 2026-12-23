# OpenBMC Build Environment

This context provides an isolated, reproducible Docker-based build environment for OpenBMC BitBake builds on a Linux host.

## Language

**Build Image**:
A Docker image containing the OpenBMC build toolchain and a non-root user account aligned with the host user's identity.
_Avoid_: Base image, toolchain image

**Build Container**:
The single named interactive Docker container started from the **Build Image** to execute OpenBMC builds against a mounted **Host Workspace**.
_Avoid_: Main container, worker container, build box

**Host Workspace**:
The host-side directory set mounted into the **Build Container**, consisting of the OpenBMC source tree and the BitBake download and sstate caches.
_Avoid_: Project folder, mount set, volume layout

**Additional Shell**:
A secondary interactive shell session attached to an already-running **Build Container** without owning the container's lifecycle.
_Avoid_: Subshell, sidecar shell, extra terminal
