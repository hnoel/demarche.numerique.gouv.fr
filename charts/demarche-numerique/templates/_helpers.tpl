{{- define "dn.env" -}}
{{- range .Values.env }}
{{- if not (has .name (list "REDIS_URL" "REDIS_CACHE_URL" "REDIS_CACHE_SSL")) }}
- name: {{ .name }}
  value: {{ .value | quote }}
{{- end }}
{{- end }}
- name: REDIS_URL
  value: "redis://{{ .Release.Name }}-valkey:6379/0"
- name: REDIS_CACHE_URL
  value: "redis://{{ .Release.Name }}-valkey-cache:6379/0"
- name: REDIS_CACHE_SSL
  value: ""
{{- end -}}
