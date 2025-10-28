#!/bin/bash
#
# ProbeOps Pipeline Guard
# Deployment quality gate using ProbeOps diagnostic API
#
# Usage:
#   ./probeops-pipeline-guard.sh baseline    # Capture pre-deployment baseline
#   ./probeops-pipeline-guard.sh validate    # Validate post-deployment against baseline
#
# Environment Variables Required:
#   PROBEOPS_API_URL       - ProbeOps API base URL (default: https://probeops.com)
#   PROBEOPS_API_KEY       - Your ProbeOps API key (REQUIRED)
#   TARGET_URL             - Your application URL to test (REQUIRED)
#   PERF_THRESHOLD         - Performance degradation threshold multiplier (default: 2.0 = 2x baseline)
#   PERF_THRESHOLD_MS      - Absolute performance threshold in milliseconds (optional, overrides PERF_THRESHOLD)
#
# Environment Variables Optional (for customization):
#   HEALTH_ENDPOINT        - Health check endpoint (default: /api/health)
#   CONTENT_KEYWORD        - Keyword to verify in page content (default: none, skips content check)
#   API_TEST_ENDPOINT      - API endpoint to test (default: none, skips API check)
#   API_EXPECTED_STATUS    - Expected HTTP status for API test (default: 200)
#
# Exit Codes:
#   0 - All checks passed
#   1 - Checks failed (deployment should rollback)
#   2 - Configuration error
#

set -e

# ============================================
# Configuration
# ============================================

PROBEOPS_API_URL="${PROBEOPS_API_URL:-https://probeops.com}"
PROBEOPS_API_KEY="${PROBEOPS_API_KEY:-}"
TARGET_URL="${TARGET_URL:-}"
PERF_THRESHOLD="${PERF_THRESHOLD:-2.0}"
PERF_THRESHOLD_MS="${PERF_THRESHOLD_MS:-}"  # Optional absolute threshold in milliseconds
BASELINE_FILE="${BASELINE_FILE:-/tmp/probeops-baseline.json}"
DELAY_BETWEEN_CHECKS=2  # Seconds between checks (respect concurrency limits)

# Customizable check parameters
HEALTH_ENDPOINT="${HEALTH_ENDPOINT:-/api/health}"
CONTENT_KEYWORD="${CONTENT_KEYWORD:-}"  # If empty, content check is skipped
API_TEST_ENDPOINT="${API_TEST_ENDPOINT:-}"  # If empty, API check is skipped
API_EXPECTED_STATUS="${API_EXPECTED_STATUS:-200}"


# ============================================
# Colors & Logging
# ============================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${BLUE}ℹ${NC} $1"
}

log_success() {
    echo -e "${GREEN}✅${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}⚠️${NC} $1"
}

log_error() {
    echo -e "${RED}❌${NC} $1"
}

# ============================================
# Validation
# ============================================

validate_config() {
    if [ -z "$PROBEOPS_API_KEY" ]; then
        log_error "PROBEOPS_API_KEY environment variable is required"
        echo "Set it with: export PROBEOPS_API_KEY='your-api-key'"
        exit 2
    fi

    if [ -z "$TARGET_URL" ]; then
        log_error "TARGET_URL environment variable is required"
        echo "Set it with: export TARGET_URL='https://yourapp.com'"
        exit 2
    fi

    log_success "Configuration validated"
}

# ============================================
# ProbeOps API Call (with retry)
# ============================================

call_probeops() {
    local tool=$1
    local params=$2
    local max_retries=3
    local retry=0

    while [ $retry -lt $max_retries ]; do
        response=$(curl -s -X POST "${PROBEOPS_API_URL}/api/diagnostics/run" \
            -H "Content-Type: application/json" \
            -H "X-API-Key: ${PROBEOPS_API_KEY}" \
            -d "{\"tool\": \"${tool}\", \"params\": ${params}}" 2>&1)

        if [ $? -eq 0 ] && echo "$response" | jq -e '.success' > /dev/null 2>&1; then
            echo "$response"
            return 0
        fi

        retry=$((retry + 1))
        if [ $retry -lt $max_retries ]; then
            log_warning "API call failed, retrying ($retry/$max_retries)..."
            sleep 2
        fi
    done

    log_error "API call failed after $max_retries attempts"
    return 1
}

# ============================================
# Check 1: Performance & Health (curl)
# ============================================

check_performance() {
    log_info "Check 1/3: Performance & Health Check (curl)" >&2

    local params="{\"target\": \"${TARGET_URL}${HEALTH_ENDPOINT}\", \"method\": \"GET\"}"
    local response=$(call_probeops "curl" "$params")

    if [ $? -ne 0 ]; then
        return 1
    fi

    # Extract metrics from the result field (raw text)
    local result=$(echo "$response" | jq -r '.data.result')
    local http_code=$(echo "$result" | grep 'http_code' | cut -d':' -f2 | tr -d '[:space:]')
    local time_total=$(echo "$result" | grep 'time_total' | cut -d':' -f2 | tr -d '[:space:]')
    local time_starttransfer=$(echo "$result" | grep 'time_starttransfer' | cut -d':' -f2 | tr -d '[:space:]')
    local execution_time=$(echo "$response" | jq -r '.data.execution_time')
    local timestamp=$(echo "$response" | jq -r '.data.created_at')

    log_success "HTTP Status: $http_code" >&2
    log_success "Total Time: ${time_total}s (${execution_time}ms execution)" >&2
    log_success "TTFB: ${time_starttransfer}s" >&2

    # Store metrics in simplified JSON (output to stdout only)
    cat <<EOF
{
    "tool": "curl",
    "http_code": $http_code,
    "execution_time": $execution_time,
    "time_total": $time_total,
    "time_starttransfer": $time_starttransfer,
    "timestamp": "$timestamp"
}
EOF
}

# ============================================
# Check 2: Content Verification (keyword_check)
# ============================================

check_content() {
    # Skip if no keyword configured
    if [ -z "$CONTENT_KEYWORD" ]; then
        log_info "Check 2/3: Content Verification - SKIPPED (no CONTENT_KEYWORD set)" >&2
        cat <<EOF
{
    "tool": "keyword_check",
    "skipped": true,
    "reason": "CONTENT_KEYWORD not configured"
}
EOF
        return 0
    fi

    log_info "Check 2/3: Content Verification (keyword_check)" >&2

    sleep $DELAY_BETWEEN_CHECKS

    local params="{\"target\": \"${TARGET_URL}\", \"keyword\": \"${CONTENT_KEYWORD}\"}"
    local response=$(call_probeops "keyword_check" "$params")

    if [ $? -ne 0 ]; then
        return 1
    fi

    # Check if keyword found
    local result=$(echo "$response" | jq -r '.data.result')
    local found=$(echo "$result" | grep -o "found: True" || echo "found: False")

    if [[ "$found" == *"True"* ]]; then
        log_success "Keyword '${CONTENT_KEYWORD}' found in page content" >&2
    else
        log_error "Keyword '${CONTENT_KEYWORD}' NOT found in page content" >&2
        return 1
    fi

    # Store metrics in simplified JSON (output to stdout only)
    local execution_time=$(echo "$response" | jq -r '.data.execution_time')
    local timestamp=$(echo "$response" | jq -r '.data.created_at')
    cat <<EOF
{
    "tool": "keyword_check",
    "keyword_found": true,
    "keyword": "${CONTENT_KEYWORD}",
    "execution_time": $execution_time,
    "timestamp": "$timestamp"
}
EOF
}

# ============================================
# Check 3: API Business Logic (api_health)
# ============================================

check_api_logic() {
    # Skip if no API endpoint configured
    if [ -z "$API_TEST_ENDPOINT" ]; then
        log_info "Check 3/3: API Business Logic - SKIPPED (no API_TEST_ENDPOINT set)" >&2
        cat <<EOF
{
    "tool": "api_health",
    "skipped": true,
    "reason": "API_TEST_ENDPOINT not configured"
}
EOF
        return 0
    fi

    log_info "Check 3/3: API Business Logic (api_health)" >&2

    sleep $DELAY_BETWEEN_CHECKS

    local params="{\"target\": \"${TARGET_URL}${API_TEST_ENDPOINT}\", \"method\": \"GET\", \"expected_status\": ${API_EXPECTED_STATUS}}"
    local response=$(call_probeops "api_health" "$params")

    if [ $? -ne 0 ]; then
        return 1
    fi

    # Check status match
    local result=$(echo "$response" | jq -r '.data.result')
    local match=$(echo "$result" | grep -o "Match: True" || echo "Match: False")

    if [[ "$match" == *"True"* ]]; then
        log_success "API endpoint returned expected status ${API_EXPECTED_STATUS}" >&2
    else
        log_error "API endpoint status mismatch (expected ${API_EXPECTED_STATUS})" >&2
        return 1
    fi

    # Store metrics in simplified JSON (output to stdout only)
    local execution_time=$(echo "$response" | jq -r '.data.execution_time')
    local timestamp=$(echo "$response" | jq -r '.data.created_at')
    cat <<EOF
{
    "tool": "api_health",
    "status_match": true,
    "endpoint": "${API_TEST_ENDPOINT}",
    "expected_status": ${API_EXPECTED_STATUS},
    "execution_time": $execution_time,
    "timestamp": "$timestamp"
}
EOF
}

# ============================================
# Baseline Mode: Capture Pre-Deployment State
# ============================================

capture_baseline() {
    log_info "==================================="
    log_info "ProbeOps Pipeline Guard - BASELINE"
    log_info "==================================="
    log_info "Target: $TARGET_URL"
    log_info "Health Endpoint: $HEALTH_ENDPOINT"
    [ -n "$CONTENT_KEYWORD" ] && log_info "Content Keyword: $CONTENT_KEYWORD" || log_info "Content Check: Disabled"
    [ -n "$API_TEST_ENDPOINT" ] && log_info "API Test Endpoint: $API_TEST_ENDPOINT" || log_info "API Check: Disabled"
    log_info ""

    validate_config

    # Run all 3 checks and store results
    local perf_result=$(check_performance)
    if [ $? -ne 0 ]; then
        log_error "Performance check failed"
        exit 1
    fi

    local content_result=$(check_content)
    if [ $? -ne 0 ]; then
        log_error "Content check failed"
        exit 1
    fi

    local api_result=$(check_api_logic)
    if [ $? -ne 0 ]; then
        log_error "API logic check failed"
        exit 1
    fi

    # Combine results into baseline JSON using jq's --argjson for proper JSON merging
    jq -n \
        --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --arg target_url "$TARGET_URL" \
        --arg health_endpoint "$HEALTH_ENDPOINT" \
        --arg content_keyword "$CONTENT_KEYWORD" \
        --arg api_test_endpoint "$API_TEST_ENDPOINT" \
        --argjson performance "$perf_result" \
        --argjson content "$content_result" \
        --argjson api_logic "$api_result" \
        '{
            baseline_timestamp: $timestamp,
            target_url: $target_url,
            config: {
                health_endpoint: $health_endpoint,
                content_keyword: $content_keyword,
                api_test_endpoint: $api_test_endpoint
            },
            checks: {
                performance: $performance,
                content: $content,
                api_logic: $api_logic
            }
        }' > "$BASELINE_FILE"

    log_success "Baseline captured successfully!"
    log_info "Baseline saved to: $BASELINE_FILE"
    echo ""
    log_info "Baseline Summary:"
    cat "$BASELINE_FILE" | jq '.checks | {
        performance_time: .performance.execution_time,
        content_check: (if .content.skipped then "skipped" else "enabled" end),
        api_check: (if .api_logic.skipped then "skipped" else "enabled" end)
    }'
}

# ============================================
# Validate Mode: Compare Against Baseline
# ============================================

validate_deployment() {
    log_info "======================================"
    log_info "ProbeOps Pipeline Guard - VALIDATION"
    log_info "======================================"
    log_info "Target: $TARGET_URL"
    log_info ""

    validate_config

    # Check if baseline exists
    if [ ! -f "$BASELINE_FILE" ]; then
        log_error "Baseline file not found: $BASELINE_FILE"
        log_error "Run './probeops-pipeline-guard.sh baseline' first"
        exit 2
    fi

    log_info "Loading baseline from: $BASELINE_FILE"

    # Load baseline metrics
    local baseline_perf_time=$(cat "$BASELINE_FILE" | jq -r '.checks.performance.execution_time')
    local baseline_ttfb=$(cat "$BASELINE_FILE" | jq -r '.checks.performance.time_total' | grep 'time_starttransfer' | cut -d':' -f2 || echo "0")

    log_info "Baseline performance: ${baseline_perf_time}ms"
    log_info ""

    # Run all 3 checks
    local failures=0

    # Check 1: Performance
    local perf_result=$(check_performance)
    if [ $? -ne 0 ]; then
        log_error "Performance check failed"
        failures=$((failures + 1))
    else
        local current_perf_time=$(echo "$perf_result" | jq -r '.execution_time')
        local threshold

        # Use absolute threshold if provided, otherwise use relative multiplier
        if [ -n "$PERF_THRESHOLD_MS" ]; then
            threshold="$PERF_THRESHOLD_MS"
            log_info "Using absolute performance threshold: ${threshold}ms"
        else
            threshold=$(echo "$baseline_perf_time * $PERF_THRESHOLD" | bc)
            log_info "Using relative performance threshold: ${PERF_THRESHOLD}x baseline = ${threshold}ms"
        fi

        if (( $(echo "$current_perf_time > $threshold" | bc -l) )); then
            log_error "Performance regression detected!"
            log_error "Baseline: ${baseline_perf_time}ms, Current: ${current_perf_time}ms"
            if [ -n "$PERF_THRESHOLD_MS" ]; then
                log_error "Absolute Threshold: ${threshold}ms"
            else
                log_error "Relative Threshold: ${threshold}ms (${PERF_THRESHOLD}x baseline)"
            fi
            failures=$((failures + 1))
        else
            log_success "Performance within acceptable range"
            log_success "Baseline: ${baseline_perf_time}ms, Current: ${current_perf_time}ms, Threshold: ${threshold}ms"
        fi
    fi

    echo ""

    # Check 2: Content
    local content_result=$(check_content)
    if [ $? -ne 0 ]; then
        log_error "Content check failed"
        failures=$((failures + 1))
    fi

    echo ""

    # Check 3: API Logic
    local api_result=$(check_api_logic)
    if [ $? -ne 0 ]; then
        log_error "API logic check failed"
        failures=$((failures + 1))
    fi

    echo ""
    log_info "======================================"

    if [ $failures -eq 0 ]; then
        log_success "✅ ALL CHECKS PASSED - Deployment is healthy!"
        log_info "======================================"
        exit 0
    else
        log_error "❌ $failures CHECK(S) FAILED - Deployment should ROLLBACK!"
        log_info "======================================"
        exit 1
    fi
}

# ============================================
# Main
# ============================================

main() {
    case "${1:-}" in
        baseline)
            capture_baseline
            ;;
        validate)
            validate_deployment
            ;;
        *)
            echo "ProbeOps Pipeline Guard"
            echo ""
            echo "Usage:"
            echo "  $0 baseline    # Capture pre-deployment baseline"
            echo "  $0 validate    # Validate post-deployment"
            echo ""
            echo "Required Environment Variables:"
            echo "  PROBEOPS_API_KEY      - Your ProbeOps API key"
            echo "  TARGET_URL            - Your application URL"
            echo ""
            echo "Optional Environment Variables:"
            echo "  PROBEOPS_API_URL      - ProbeOps API URL (default: https://probeops.com)"
            echo "  PERF_THRESHOLD        - Performance threshold multiplier (default: 2.0)"
            echo "  PERF_THRESHOLD_MS     - Absolute performance threshold in ms (overrides PERF_THRESHOLD)"
            echo "  HEALTH_ENDPOINT       - Health check endpoint (default: /api/health)"
            echo "  CONTENT_KEYWORD       - Keyword to verify in content (default: none)"
            echo "  API_TEST_ENDPOINT     - API endpoint to test (default: none)"
            echo "  API_EXPECTED_STATUS   - Expected HTTP status (default: 200)"
            echo ""
            echo "Example:"
            echo "  export PROBEOPS_API_KEY='your-key-here'"
            echo "  export TARGET_URL='https://yourapp.com'"
            echo "  export CONTENT_KEYWORD='Welcome'"
            echo "  export API_TEST_ENDPOINT='/api/health'"
            echo "  $0 baseline"
            echo "  # ... deploy your application ..."
            echo "  $0 validate"
            exit 2
            ;;
    esac
}

main "$@"
