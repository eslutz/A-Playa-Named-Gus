# The release candidate and internal TestFlight workflows both use PCC signing.
is_gus_distribution_workflow() {
  case "$(printf '%s' "${CI_WORKFLOW_ID:-}" | tr '[:upper:]' '[:lower:]')" in
    559f9de9-14d5-4b85-a091-8c3598fa346f|c89f9fb4-c642-4f41-8d2e-c1a5c99d8912) return 0 ;;
    *) return 1 ;;
  esac
}
