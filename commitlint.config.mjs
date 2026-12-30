// CI's commitlint (.github/workflows/ci.yml). Body and footer match scripts/check-commit-msg.sh, the local hook.
export default {
  extends: ['@commitlint/config-conventional'],
  rules: {
    'body-max-line-length': [2, 'always', 300],
    'footer-max-line-length': [2, 'always', 300],
  },
};
