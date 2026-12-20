initContainers:
  - name: velero-plugin-for-aws
    image: velero/velero-plugin-for-aws:@@VELERO_AWS_PLUGIN@@
    volumeMounts:
      - mountPath: /target
        name: plugins

configuration:
  backupStorageLocation:
    - name: default
      provider: aws
      bucket: velero
      default: true
      config:
        region: us-east-1
        s3ForcePathStyle: "true"
        s3Url: http://@@S3_HOST@@:8333
        checksumAlgorithm: ""
  volumeSnapshotLocation: []
  uploaderType: kopia
  defaultVolumesToFsBackup: true

credentials:
  useSecret: true
  existingSecret: velero-s3

snapshotsEnabled: false
deployNodeAgent: true

resources:
  requests:
    cpu: 50m
    memory: 96Mi
  limits:
    memory: 384Mi

nodeAgent:
  resources:
    requests:
      cpu: 20m
      memory: 64Mi
    limits:
      memory: 384Mi

schedules:
  app-daily:
    disabled: false
    schedule: "0 2 * * *"
    useOwnerReferencesInBackup: false
    template:
      ttl: 168h0m0s
      includedNamespaces:
        - app
        - vault
      storageLocation: default
  platform-weekly:
    disabled: false
    schedule: "0 3 * * 0"
    useOwnerReferencesInBackup: false
    template:
      ttl: 720h0m0s
      includedNamespaces:
        - "*"
      excludedNamespaces:
        - logging
      defaultVolumesToFsBackup: false
      storageLocation: default
