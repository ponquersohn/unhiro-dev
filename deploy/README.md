# Deployment image records

`nonprod/images.yaml` and `prod/images.yaml` record the desired backend and
frontend image pair for each environment. They pin OCI digests, so moving
`nonprod`, `prod`, or `latest` tags cannot change an in-progress rollout.

Update a record after selecting and testing a compatible pair. Use the backend
image reference from that record for the database setup Job, API Deployment,
and worker Deployment; use its frontend reference for the frontend Deployment.
Run the setup Job to completion before rolling out the workloads.

The hosted demo is not driven by these records. Its image pair is pinned in the
private `unhiro-infra` repository, which the server deploys from.

These records do not currently drive a Kubernetes controller or prove that a
cluster has deployed the pair. Deployment automation must read them and report
rollout status before the repository can serve as an actual deployment history.
Keep credentials in Kubernetes Secrets and local operational notes in the
ignored `.localconfig`.
