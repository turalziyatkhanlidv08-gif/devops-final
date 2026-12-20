{{- define "app.name" -}}
{{- .Chart.Name -}}
{{- end -}}

{{- define "app.labels" -}}
app.kubernetes.io/name: {{ include "app.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Values.image.tag | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}

{{- define "app.apiSelector" -}}
app.kubernetes.io/name: {{ include "app.name" . }}
app.kubernetes.io/component: api
{{- end -}}

{{- define "app.dbSelector" -}}
app.kubernetes.io/name: {{ include "app.name" . }}
app.kubernetes.io/component: database
{{- end -}}

{{- define "app.dbHost" -}}
{{ include "app.name" . }}-postgres
{{- end -}}
