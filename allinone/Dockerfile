ARG version=v5.3.0-ce
FROM jumpserver/koko:${version} AS koko
FROM jumpserver/web:${version} AS web

FROM scratch AS s6-archives
ARG S6_OVERLAY_VERSION=3.2.2.0
ADD --checksum=sha256:85848f6baab49fb7832a5557644c73c066899ed458dd1601035cf18e7c759f26 https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-noarch.tar.xz /
ADD --checksum=sha256:5a09e2f1878dc5f7f0211dd7bafed3eee1afe4f813e872fff2ab1957f266c7c0 https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-x86_64.tar.xz /

FROM jumpserver/core:${version} AS core

ARG TOOLS="                           \
        bash-completion               \
        curl                          \
        vim                           \
        procps                        \
        net-tools                     \
        sudo                          \
        logrotate                     \
        postgresql                    \
        redis                         \
        wget                          \
        xz-utils"

ARG APT_MIRROR=http://deb.debian.org
# Core may use a private mirror; replace URI hosts while preserving repository paths.
RUN sed -i -E "/^URIs:/s@https?://[^/[:space:]]+@${APT_MIRROR%/}@g" /etc/apt/sources.list.d/debian.sources \
    && apt-get update -o APT::Update::Error-Mode=any \
    && apt-get install -y --no-install-recommends ${TOOLS} \
    && apt-get clean

# Koko includes guacd and its runtime libraries.
COPY --from=koko /opt /opt
COPY --from=koko /usr /usr

COPY --from=web /opt /opt
COPY --from=web /usr /usr
COPY --from=web /etc/nginx /etc/nginx
COPY --from=web /docker-entrypoint.d /docker-entrypoint.d
COPY --from=web /docker-entrypoint.sh /opt/web/entrypoint.sh
RUN useradd nginx \
    && mkdir -p /var/log/nginx \
    && mkdir -p /var/cache/nginx

RUN --mount=type=bind,from=s6-archives,target=/tmp/s6-archives \
    rm -rf /init /command /package /etc/s6-overlay /etc/services.d /etc/cont-init.d /etc/cont-finish.d /etc/fix-attrs.d \
    && tar -C / -Jxpf /tmp/s6-archives/s6-overlay-noarch.tar.xz \
    && tar -C / -Jxpf /tmp/s6-archives/s6-overlay-x86_64.tar.xz \
    && test -x /opt/koko/koko && test -x /opt/kael/kael \
    && test -x /opt/guacamole/sbin/guacd && test -x /opt/web/entrypoint.sh

# Copy the assembled filesystem once, without inheriting Core's volume declarations.
FROM debian:trixie-slim
COPY --from=core / /
# Redis enters its data directory before dropping privileges (the volume root can be 0700).
RUN sed -i 's|^dir /var/lib/redis$|dir .|' /etc/redis/redis.conf
COPY s6/ /etc/s6-overlay/s6-rc.d/

VOLUME /opt/data
VOLUME /opt/download

EXPOSE 80 2222
ENV LC_ALL=C.UTF-8
ENV ANSIBLE_DOCKER_ENABLED=false
ENV KAEL_ENABLED=1
ENV PLATFORM_GATEWAY_ENABLED=true
ENV S6_BEHAVIOUR_IF_STAGE2_FAILS=2
ENV PATH=/opt/py3/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

WORKDIR /opt
COPY entrypoint.sh .
ENTRYPOINT ["./entrypoint.sh"]
