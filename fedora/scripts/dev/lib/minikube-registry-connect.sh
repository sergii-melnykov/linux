#!/bin/bash
# Pods pull localhost:5050 images as ctlptl-registry:5000 on the minikube Docker network.

ensure_registry_on_minikube_network() {
  local registry_name="${REGISTRY_NAME:-ctlptl-registry}"
  local cluster_name="${CLUSTER_NAME:-minikube}"

  docker container inspect "${registry_name}" &>/dev/null || return 0
  docker container inspect "${cluster_name}" &>/dev/null || return 0
  docker network inspect "${cluster_name}" &>/dev/null || return 0

  local node_state
  node_state="$(docker inspect -f '{{.State.Status}}' "${cluster_name}" 2>/dev/null || echo missing)"
  if [[ "${node_state}" != "running" ]]; then
    return 0
  fi

  if docker network inspect "${cluster_name}" -f '{{range .Containers}}{{if eq .Name "'"${registry_name}"'"}}{{.Name}}{{end}}{{end}}' 2>/dev/null \
    | grep -q "${registry_name}"; then
    return 0
  fi

  info "Connecting ${registry_name} to Docker network ${cluster_name}..."
  if ! docker network connect "${cluster_name}" "${registry_name}"; then
    error "Could not connect ${registry_name} to ${cluster_name}."
    return 1
  fi
  success "${registry_name} attached to ${cluster_name}."
  return 0
}