{{- define "aaa.authentik.contentSecurityPolicy" -}}
{{- $staticOrigin := printf "https://static.%s" .Values.domainName -}}
{{- $idpOrigin := printf "https://idp.%s" .Values.domainName -}}
{{- $officeOrigin := printf "https://office.%s" .Values.domainName -}}
{{- printf "default-src 'self'; base-uri 'self'; object-src 'none'; script-src 'self' 'unsafe-inline' %s %s; style-src 'self' 'unsafe-inline' %s %s; img-src 'self' data: blob: %s %s; font-src 'self' data: %s %s; connect-src 'self' %s %s; frame-ancestors 'self' %s" $staticOrigin $idpOrigin $staticOrigin $idpOrigin $staticOrigin $idpOrigin $staticOrigin $idpOrigin $staticOrigin $idpOrigin $officeOrigin -}}
{{- end -}}

{{- define "aaa.authentik.responseHeaders" -}}
- name: 'Strict-Transport-Security'
  value: 'max-age=31536000; includeSubDomains'
- name: 'Content-Security-Policy'
  value: {{ include "aaa.authentik.contentSecurityPolicy" . | quote }}
{{- end -}}
