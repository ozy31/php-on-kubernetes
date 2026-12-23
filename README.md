# php-on-kubernetes

PHP-FPM and nginx on Kubernetes, done the way a production PHP platform needs:
two containers in one pod over a unix socket, a fixed worker pool sized from
the pod's memory, graceful shutdown, liveness that only restarts a hung
php-fpm, and autoscaling on worker saturation instead of CPU.

Work in progress; see the commits.
