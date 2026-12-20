deployment:
  replicas: 1
nodeSelector:
  kubernetes.io/hostname: @@INGRESS_NODE@@
ports:
  web:
    hostPort: 80
  websecure:
    hostPort: 443
ingressClass:
  enabled: true
  isDefaultClass: true
  name: traefik
providers:
  kubernetesCRD:
    enabled: true
  kubernetesIngress:
    enabled: true
    publishedService:
      enabled: true
service:
  type: LoadBalancer
  annotations:
    metallb.io/loadBalancerIPs: @@INGRESS_IP@@
logs:
  general:
    format: json
  access:
    enabled: true
    format: json
metrics:
  prometheus:
    serviceMonitor:
      enabled: true
      additionalLabels:
        release: kube-prometheus-stack
resources:
  requests:
    cpu: 50m
    memory: 64Mi
  limits:
    memory: 192Mi
