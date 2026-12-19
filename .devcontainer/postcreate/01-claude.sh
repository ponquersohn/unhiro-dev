#!/bin/bash
set -e

cat >> ~/.bashrc << 'EOF'

switchclaude() {
    case "$1" in
        pro)
            unset CLAUDE_CODE_USE_BEDROCK
            unset AWS_ACCESS_KEY_ID
            unset AWS_SECRET_ACCESS_KEY
            unset AWS_REGION
            unset ANTHROPIC_MODEL
            unset ANTHROPIC_SMALL_FAST_MODEL
            echo "Claude: Pro (OAuth)"
            ;;
        api)
            if [ ! -f ~/.env.claude.api ]; then
                echo "Error: ~/.env.claude.api not found"
                return 1
            fi
            set -a
            source ~/.env.claude.api
            set +a
            echo "Claude: API (Bedrock)"
            ;;
        *)
            echo "Usage: switchclaude [pro|api]"
            ;;
    esac
}
EOF
