# Supply Chain Security and SHA-256 Manifest

[Documentation Hub](../README.md) | [Previous: Subprocess Isolation and Resource Limits](../05-architecture/process-isolation-and-rlimits.md) | [Next: Reproducing Benchmarks Offline](../07-benchmarks-and-ci/reproducing-benchmarks-offline.md)

**Section:** 06 Security and Red Teaming  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-ci-pipeline.svg" alt="Supply Chain Security and SHA-256 Manifest" width="100%">
</p>

How `ZNNLM_MERGE_MANIFEST.json` cryptographically pins core driver, stdlib, example, and CI files against tampering.

## Verifying Release Integrity Offline

```bash
python3 - << 'EOF'
import hashlib, json, pathlib
m = json.loads(pathlib.Path("ZNNLM_MERGE_MANIFEST.json").read_text())
for rel, digest in m["sha256"].items():
    actual = hashlib.sha256(pathlib.Path(rel).read_bytes()).hexdigest()
    assert actual == digest, f"MISMATCH: {rel}"
print(f"Verified {len(m['sha256'])}/{len(m['sha256'])} SHA-256 entries.")
EOF
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
