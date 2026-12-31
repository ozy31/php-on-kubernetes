{{- define "app.name" -}}{{ .Release.Name }}{{- end }}

{{- define "app.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Values.image.php.tag | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "app.datadogLabels" -}}
{{- if .Values.datadog.enabled }}
tags.datadoghq.com/service: {{ default (include "app.name" .) .Values.datadog.service | quote }}
tags.datadoghq.com/env: {{ .Values.datadog.env | quote }}
tags.datadoghq.com/version: {{ default .Values.image.php.tag .Values.datadog.version | quote }}
{{- end }}
{{- end }}

{{- define "app.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "app.name" .) .Values.serviceAccount.name }}
{{- else -}}{{ default "default" .Values.serviceAccount.name }}
{{- end -}}
{{- end }}

{{- define "app.selector" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/* Mebibytes in a Kubernetes memory quantity (Mi or Gi only, which is all this chart accepts). */}}
{{- define "app.mib" -}}
{{- if hasSuffix "Gi" . -}}{{ mul (trimSuffix "Gi" .) 1024 }}
{{- else if hasSuffix "Mi" . -}}{{ trimSuffix "Mi" . }}
{{- else -}}{{ fail (printf "memory %q must be in Mi or Gi" .) }}
{{- end -}}
{{- end }}

{{/* Seconds in a php-fpm duration like "20s" or "1m". */}}
{{- define "app.seconds" -}}
{{- if hasSuffix "m" . -}}{{ mul (trimSuffix "m" .) 60 }}
{{- else -}}{{ trimSuffix "s" . }}
{{- end -}}
{{- end }}
