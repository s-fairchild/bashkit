FROM fetch AS builder
# The layout `make install` gives ~/.local, under /usr/local. The configs
# go in /usr/local/etc/bashkit, which os::logger_init searches after
# BASHKIT_LOG_CONFIG_DIR, /etc/bashkit and ~/.config/bashkit, so a config
# in any of those overrides the shipped one.
WORKDIR /src
COPY Makefile ./
COPY .bashkit/ .bashkit/
COPY local/ local/
RUN make install DESTDIR=/rootfs PREFIX=/usr/local CONFDIR=/usr/local/etc/bashkit

# One of the paths os::logger_init looks for logging.sh in. bash-logger is
# MIT-licensed, so its license goes with it.
COPY --from=bash-logger logging.sh LICENSE bash-logger/
RUN install -Dm644 -t /rootfs/usr/local/lib/bash-logger bash-logger/logging.sh \
  && install -Dm644 -t /rootfs/usr/local/share/licenses/bash-logger bash-logger/LICENSE
