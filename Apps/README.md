# CoRE/CoRE-Backplane Apps

This directory is designed to be used around the ArgoCD App of Apps model, it's been used as the main deployment for all of CoRE's running services across the Kubernetes infrastructure since mid-late 2021 when this repository was created

An ArgoCD [Application Resource](https://argo-cd.readthedocs.io/en/stable/user-guide/application-specification/) deployed into the CNTRL-Plane cluster configured by [./Infra/ArgoCD/ArgoCDApplications.yaml](./Infra/ArgoCD/ArogCDProd.yaml) for the main [ArgoCD](../ArgoCD/) to automatically discover the other folders within this directory to load the relevant ArgoCD applications and [ApplicationSet](https://argo-cd.readthedocs.io/en/stable/operator-manual/applicationset/applicationset-specification/) and using clusters deployed and labeled by the [BMPS](../Operations/Clusters/) it deploys the relevant services and base infrastructure, including the ArgoCD itself!

ApplicationSets are the deployment entry points that a future staging test
runner must select deliberately. The repository's planned shared runtime,
vCluster, KubeVirt, and pull-request validation model is documented in
[`docs/TESTING.md`](../docs/TESTING.md); no automated staging ApplicationSet or
pull-request environment is currently established.
