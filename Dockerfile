# syntax=docker/dockerfile:1
# Two images from one Dockerfile, deployed as two containers in one pod:
#   docker build --target php   -t php-on-kubernetes-php .
#   docker build --target nginx -t php-on-kubernetes-nginx .
ARG PHP_VERSION=8.4
ARG NGINX_VERSION=1.29

FROM php:${PHP_VERSION}-fpm-alpine AS php
# fcgi provides cgi-fcgi for the FastCGI liveness probe.
RUN apk add --no-cache fcgi \
 && docker-php-ext-install opcache \
 && rm -f /usr/local/etc/php-fpm.d/zz-docker.conf \
 && mkdir -p /sock && chown www-data:www-data /sock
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
