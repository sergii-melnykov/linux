#!/bin/bash
# After reboot, ctlptl-registry may hold 192.168.49.2 on the minikube Docker network
# while the minikube node container is still stopped — docker start minikube then fails.

minikube_docker_network_preflight() {
  local registry_name="${REGISTRY_NAME:-ctlptl-registry}"
  local cluster_name="${CLUSTER_NAME:-minikube}"

  if ! docker network inspect "${cluster_name}" &>/dev/null; then
    return 0
  fi

  local minikube_state="missing"
  if docker container inspect "${cluster_name}" &>/dev/null; then
    minikube_state="$(docker inspect -f '{{.State.Status}}' "${cluster_name}" 2>/dev/null || echo missing)"
  fi

  if [[ "${minikube_state}" == "running" ]]; then
    return 0
  fi

  if ! docker container inspect "${registry_name}" &>/dev/null; then
    return 0
  fi

  local registry_on_minikube=""
  registry_on_minikube="$(
    docker network inspect "${cluster_name}" -f '{{range .Containers}}{{if eq .Name "'"${registry_name}"'"}}{{.IPv4Address}}{{end}}{{end}}' 2>/dev/null \
      | cut -d/ -f1
  )"

  if [[ -z "${registry_on_minikube}" ]]; then
    return 0
  fi

  if [[ "${registry_on_minikube}" != "192.168.49.2" ]]; then
    warn "${registry_name} on ${cluster_name} at ${registry_on_minikube}; disconnecting while node is stopped."
  else
    info "${registry_name} holds ${registry_on_minikube}; disconnecting before node start."
  fi

  if ! docker network disconnect "${cluster_name}" "${registry_name}" 2>/dev/null; then
    error "Could not disconnect ${registry_name} from ${cluster_name} network."
    return 1
  fi

  success "Disconnected ${registry_name} from ${cluster_name} network."
  return 0
}