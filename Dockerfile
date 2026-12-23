# syntax=docker/dockerfile:1
# Two images from one Dockerfile, deployed as two containers in one pod:
#   docker build --target php   -t php-on-kubernetes-php .
#   docker build --target nginx -t php-on-kubernetes-nginx .
ARG PHP_VERSION=8.4
ARG NGINX_VERSION=1.29
# Datadog APM tracer for PHP. Empty (the default) builds without it:
#   docker build --target php --build-arg DD_TRACE_VERSION=2.1.3 ...
ARG DD_TRACE_VERSION=""

FROM php:${PHP_VERSION}-fpm-alpine AS php
ARG DD_TRACE_VERSION
# fcgi provides cgi-fcgi for the FastCGI liveness probe.
RUN apk add --no-cache fcgi \
 && docker-php-ext-install opcache \
 && rm -f /usr/local/etc/php-fpm.d/zz-docker.conf \
 && mkdir -p /sock && chown www-data:www-data /sock
# The tracer reads DD_* from the environment (set by the chart); with no agent
# reachable it drops spans and the application is unaffected.
SHELL ["/bin/ash", "-eo", "pipefail", "-c"]
RUN if [ -n "$DD_TRACE_VERSION" ]; then \
      apk add --no-cache libgcc \
      && curl -sSfL -o /tmp/datadog-setup.php \
        "https://github.com/DataDog/dd-trace-php/releases/download/${DD_TRACE_VERSION}/datadog-setup.php" \
      && php /tmp/datadog-setup.php --php-bin=all \
      && rm -f /tmp/datadog-setup.php; \
    fi
COPY docker/php/php.ini /usr/local/etc/php/conf.d/zz-app.ini
COPY docker/php/zz-pool.conf /usr/local/etc/php-fpm.d/zz-pool.conf
COPY docker/php/zz-global.conf /usr/local/etc/php-fpm.d/zz-global.conf
COPY docker/php/fpm-ping /usr/local/bin/fpm-ping
COPY --chown=root:root app/ /app/
# Defaults; the chart overrides them from the pod's resources.
ENV FPM_MAX_CHILDREN=8 \
    FPM_REQUEST_TIMEOUT=30s \
    FPM_SHUTDOWN_TIMEOUT=20s \
    PHP_MEMORY_LIMIT=128M
WORKDIR /app
# Numeric uid so runAsNonRoot can verify it. www-data is 82 on Alpine.
USER 82:82
# The base image sets STOPSIGNAL SIGQUIT: graceful shutdown of php-fpm.

FROM nginxinc/nginx-unprivileged:${NGINX_VERSION}-alpine AS nginx
COPY docker/nginx/default.conf /etc/nginx/conf.d/default.conf
# No application files here: every request goes to php-fpm, which has its own copy.
USER 101:101
