nfs:
  server: @@NFS_SERVER@@
  path: @@NFS_PATH@@
  mountOptions:
    - nfsvers=4.1
storageClass:
  name: nfs-client
  defaultClass: true
  reclaimPolicy: Delete
  archiveOnDelete: true
  allowVolumeExpansion: true
resources:
  requests:
    cpu: 10m
    memory: 24Mi
  limits:
    memory: 64Mi
