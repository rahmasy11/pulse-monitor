{{- define "pulse-monitor.name" -}}
{{- .Chart.Name -}}
{{- end }}

{{- define "pulse-monitor.fullname" -}}
{{- printf "%s-%s" .Release.Name .Chart.Name -}}
{{- end }}

{{- define "pulse-monitor.labels" -}}
app.kubernetes.io/name: {{ include "pulse-monitor.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "pulse-monitor.selectorLabels" -}}
app.kubernetes.io/name: {{ include "pulse-monitor.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}