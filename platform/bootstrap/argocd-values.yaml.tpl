global:
  domain: argocd.@@BASE_DOMAIN@@

configs:
  params:
    server.insecure: true
  cm:
    application.resourceTrackingMethod: annotation
    accounts.viewer: login
    admin.enabled: "true"
    timeout.reconciliation: 120s
  rbac:
    policy.default: ""
    policy.csv: |
      p, role:platform-viewer, applications, get, */*, allow
      p, role:platform-viewer, projects, get, *, allow
      p, role:platform-viewer, logs, get, */*, allow
      g, viewer, role:platform-viewer

dex:
  enabled: false

notifications:
  enabled: false

server:
  ingress:
    enabled: true
    ingressClassName: traefik
    annotations:
      cert-manager.io/cluster-issuer: lab-ca
    tls: true
  resources:
    requests:
      cpu: 50m
      memory: 96Mi
    limits:
      memory: 256Mi

controller:
  resources:
    requests:
      cpu: 100m
      memory: 256Mi
    limits:
      memory: 768Mi

repoServer:
  volumes:
    - name: ca-bundle
      configMap:
        name: corp-ca-bundle
  volumeMounts:
    - name: ca-bundle
      mountPath: /etc/ssl/certs/ca-certificates.crt
      subPath: ca-certificates.crt
      readOnly: true
  resources:
    requests:
      cpu: 50m
      memory: 96Mi
    limits:
      memory: 384Mi

applicationSet:
  resources:
    requests:
      cpu: 10m
      memory: 32Mi
    limits:
      memory: 128Mi

redis:
  resources:
    requests:
      cpu: 10m
      memory: 32Mi
    limits:
      memory: 128Mi
