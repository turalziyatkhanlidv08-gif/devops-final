global:
  enabled: true

injector:
  enabled: true
  resources:
    requests:
      cpu: 10m
      memory: 32Mi
    limits:
      memory: 96Mi

server:
  standalone:
    enabled: true
    config: |
      ui = true
      listener "tcp" {
        tls_disable     = 1
        address         = "[::]:8200"
        cluster_address = "[::]:8201"
      }
      storage "file" {
        path = "/vault/data"
      }
  dataStorage:
    enabled: true
    size: 1Gi
    storageClass: nfs-client
  auditStorage:
    enabled: true
    size: 1Gi
    storageClass: nfs-client
  ingress:
    enabled: true
    ingressClassName: traefik
    annotations:
      cert-manager.io/cluster-issuer: lab-ca
    hosts:
      - host: vault.@@BASE_DOMAIN@@
    tls:
      - secretName: vault-tls
        hosts:
          - vault.@@BASE_DOMAIN@@
  resources:
    requests:
      cpu: 50m
      memory: 96Mi
    limits:
      memory: 256Mi

ui:
  enabled: true
