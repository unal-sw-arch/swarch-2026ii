param(
    [ValidateSet("kind", "minikube", "docker-desktop")]
    [string]$Cluster = "docker-desktop"
)

$ErrorActionPreference = "Stop"
Set-Location (Resolve-Path (Join-Path $PSScriptRoot ".."))

docker build -t pantech-api-gateway:lab6 ./api-gateway
if ($LASTEXITCODE -ne 0) {
    throw "Could not build pantech-api-gateway:lab6."
}

switch ($Cluster) {
    "kind" {
        $clusterExists = kind get clusters 2>$null | Where-Object { $_ -eq "swarch-cluster" }
        if (-not $clusterExists) {
            kind create cluster --name swarch-cluster
            if ($LASTEXITCODE -ne 0) {
                throw "Could not create the kind cluster."
            }
        }
        kubectl config use-context kind-swarch-cluster
        if ($LASTEXITCODE -ne 0) {
            throw "Could not select the kind-swarch-cluster context."
        }
        kind load docker-image pantech-api-gateway:lab6 --name swarch-cluster
        if ($LASTEXITCODE -ne 0) {
            throw "Could not load pantech-api-gateway:lab6 into kind."
        }
    }
    "minikube" {
        minikube start
        if ($LASTEXITCODE -ne 0) {
            throw "Could not start Minikube."
        }
        kubectl config use-context minikube
        if ($LASTEXITCODE -ne 0) {
            throw "Could not select the minikube context."
        }
        minikube image load pantech-api-gateway:lab6
        if ($LASTEXITCODE -ne 0) {
            throw "Could not load pantech-api-gateway:lab6 into Minikube."
        }
    }
    "docker-desktop" {
        kubectl config use-context docker-desktop
        if ($LASTEXITCODE -ne 0) {
            throw "Enable Kubernetes in Docker Desktop before running this script."
        }
    }
}

kubectl config current-context
if ($LASTEXITCODE -ne 0) {
    throw "No Kubernetes context is available."
}
kubectl apply -k k8s
if ($LASTEXITCODE -ne 0) {
    throw "Could not apply the Kubernetes manifests."
}
kubectl rollout status deployment/pantech-redis
if ($LASTEXITCODE -ne 0) {
    throw "Redis did not become ready."
}
kubectl rollout status deployment/pantech-api-gateway
if ($LASTEXITCODE -ne 0) {
    throw "The API Gateway did not become ready."
}

kubectl get nodes
if ($LASTEXITCODE -ne 0) {
    throw "Could not list Kubernetes nodes."
}
kubectl get deployment,replicaset,pods,services,endpointslices -o wide
if ($LASTEXITCODE -ne 0) {
    throw "Could not list deployed resources."
}
