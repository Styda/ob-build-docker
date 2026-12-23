FROM ubuntu:jammy

ARG DEBIAN_FRONTEND=noninteractive

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

RUN apt-get update && \
    apt-get install -y \
        build-essential \
        chrpath \
        cpio \
        debianutils \
        diffstat \
        file \
        gawk \
        git \
        git-lfs \
        iputils-ping \
        libdata-dumper-simple-perl \
        libsdl1.2-dev \
        libthread-queue-any-perl \
        locales \
        lz4 \
        python3 \
        python3-git \
        python3-jinja2 \
        python3-pexpect \
        python3-pip \
        rsync \
        socat \
        subversion \
        texinfo \
        unzip \
        vim \
        wget \
        xz-utils \
        zstd && \
    locale-gen en_US.UTF-8 && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

ENV LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8 \
    LANGUAGE=en_US:en

ARG userid
ARG groupid

RUN if [ "${userid}" = 0 ] || [ "${groupid}" = 0 ]; then exit 1; fi && \
    existing_group="$(getent group "${groupid}" | cut -d: -f1)" && \
    if [ -n "${existing_group}" ]; then \
        groupmod --new-name builder "${existing_group}"; \
    else \
        groupadd --gid "${groupid}" builder; \
    fi && \
    existing_user="$(getent passwd "${userid}" | cut -d: -f1)" && \
    if [ -n "${existing_user}" ]; then \
        usermod --login builder --home /home/builder --gid builder --shell /bin/bash "${existing_user}"; \
    else \
        useradd --create-home --uid "${userid}" --gid builder --shell /bin/bash builder; \
    fi && \
    mkdir -p /home/builder/obmc && \
    chown builder:builder /home/builder/obmc

ENV HOME=/home/builder \
    USER=builder \
    USERNAME=builder

USER builder
WORKDIR /home/builder/obmc

CMD ["/bin/bash", "-i"]