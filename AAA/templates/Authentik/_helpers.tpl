{{- define "aaa.authentik.contentSecurityPolicy" -}}
{{- $staticOrigin := printf "https://static.%s" .Values.domainName -}}
{{- $idpOrigin := printf "https://idp.%s" .Values.domainName -}}
{{- printf "default-src 'self'; base-uri 'self'; object-src 'none'; script-src 'self' %s %s; style-src 'self' 'unsafe-inline' %s %s; img-src 'self' data: blob: %s %s; font-src 'self' data: %s %s; connect-src 'self' %s %s" $staticOrigin $idpOrigin $staticOrigin $idpOrigin $staticOrigin $idpOrigin $staticOrigin $idpOrigin $staticOrigin $idpOrigin -}}
{{- end -}}

{{- define "aaa.authentik.responseHeaders" -}}
- name: 'Strict-Transport-Security'
  value: 'max-age=31536000; includeSubDomains'
- name: 'Content-Security-Policy'
  value: {{ include "aaa.authentik.contentSecurityPolicy" . | quote }}
{{- end -}}
