{{/* Public base URL without a trailing slash. */}}
{{- define "kommonitor.url" -}}
{{ required "externalUrl must be set" .Values.externalUrl | trimSuffix "/" }}
{{- end }}

{{/* Hostname from externalUrl. */}}
{{- define "kommonitor.host" -}}
{{ include "kommonitor.url" . | trimPrefix "http://" | trimPrefix "https://" }}
{{- end }}

{{/*
Recommended labels. Usage:
  include "kommonitor.labels" (dict "root" $ "name" "kommonitor" "component" "web-client")
Selectors use "kommonitor.selectorLabels" only.
*/}}
{{- define "kommonitor.selectorLabels" -}}
app.kubernetes.io/name: {{ required "kommonitor.selectorLabels: name is required" .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ required "kommonitor.selectorLabels: component is required" .component }}
{{- end }}

{{- define "kommonitor.labels" -}}
{{ include "kommonitor.selectorLabels" . }}
app.kubernetes.io/part-of: kommonitor
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Connection settings of one database (svc: dataManagement, keycloak, prefect),
either from `database` or from the bundled PostgreSQL. Usage:
  $db := fromYaml (include "kommonitor.db" (dict "root" $ "svc" "keycloak"))
*/}}
{{- define "kommonitor.db" -}}
{{- $v := .root.Values }}
{{- if $v.postgresql.enabled }}
host: kommonitor-postgresql
port: "5432"
name: {{ index (dict "dataManagement" "kommonitor" "keycloak" "keycloak" "prefect" "prefect") .svc }}
existingSecret: kommonitor-postgresql
usernameKey: {{ .svc }}-username
passwordKey: {{ .svc }}-password
{{- else }}
{{- $c := index $v.database .svc }}
host: {{ $v.database.host | quote }}
port: {{ $v.database.port | quote }}
name: {{ $c.name | quote }}
existingSecret: {{ $c.existingSecret | quote }}
usernameKey: {{ $c.usernameKey | quote }}
passwordKey: {{ $c.passwordKey | quote }}
{{- end }}
{{- end }}

{{/*
Hook annotations (Argo CD maps Helm hooks to its own phases).
Usage: include "kommonitor.hook" (dict "hook" "pre-install,pre-upgrade" "weight" "-1" "job" true)
Jobs are deleted after success, RBAC objects are kept until the next run.
*/}}
{{- define "kommonitor.hook" -}}
helm.sh/hook: {{ .hook }}
helm.sh/hook-weight: {{ .weight | quote }}
helm.sh/hook-delete-policy: {{ if .job }}before-hook-creation,hook-succeeded{{ else }}before-hook-creation{{ end }}
{{- end }}
