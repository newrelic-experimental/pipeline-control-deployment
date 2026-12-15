# Agent Configuration

How to point a telemetry sender at the gateway and make it trust the gateway's certificate. The Terraform modules deliver the CA to the cluster; telling each runtime to use it is per language and is your job.

Two things are needed for every sender:

1. **Where to send** (the HOST): the gateway hostname the sender connects to.
2. **What to trust**: the CA that signed the gateway's certificate, unless the certificate comes from a public CA.

> **Validation status.** Only the **Node.js APM agent** has been run end to end against this repo (intra-cluster and out-of-cluster, on Azure). Every other row below comes from the vendor's documented settings and has **not** been validated here. Treat it as a starting point and verify with a test message before relying on it.

## 1. Where to send

| Topology | Hostname the sender uses | Notes |
|---|---|---|
| Intra-cluster (NGINX) | `pcg-nginx.newrelic.svc.cluster.local` | HTTPS on 443, plain HTTP on 80 (only with TLS off) |
| Intra-cluster (Kong) | `pcg-kong-kong-proxy.newrelic.svc.cluster.local` | If you changed Kong's `release_name`, the name changes with it |
| Out-of-cluster | the private DNS name you set as `pcg_hostname` (default `pcg.internal.newrelic`) | Resolves only inside networks linked to the private zone |

The hostname must be one the certificate covers, or the sender fails with `x509: certificate is not valid for any names` (or the runtime's equivalent).

Use the **hostname only** for settings named `HOST`. Use a full URL (`https://...`) for settings named `ENDPOINT`.

| Port | Protocol |
|---|---|
| 443 | HTTPS through the proxy or ingress (all OTLP HTTP paths and the New Relic agent paths) |
| 4318 | OTLP HTTP (in-cluster Service) |
| 4317 | OTLP gRPC. **Plaintext** through NGINX and through the Azure internal load balancer. Decide whether that is acceptable for your network. |
| 443 (gRPC) | OTLP gRPC over TLS through Kong only. Drop any "insecure" flag in the sender and trust the CA. |

## 2. What to trust

The CA bundle is written into the sender's cluster as the Secret `pcg-ca-bundle` (keys `ca.crt` and `pcg-ca.pem`). Mount it into the pod, then point the runtime at the mounted file.

```yaml
volumeMounts:
  - name: pcg-ca
    mountPath: /certs
    readOnly: true
volumes:
  - name: pcg-ca
    secret:
      secretName: pcg-ca-bundle
```

## 3. Per language

| Sender | HOST setting | CA trust setting | Status |
|---|---|---|---|
| Node.js APM agent | `NEW_RELIC_HOST=<hostname>` | `NODE_EXTRA_CA_CERTS=/certs/ca.crt` | **Validated** |
| Python APM agent | `NEW_RELIC_HOST=<hostname>` | `NEW_RELIC_CA_BUNDLE_PATH=/certs/ca.crt` | Per vendor docs, not validated |
| Ruby APM agent | `NEW_RELIC_HOST=<hostname>` | `NEW_RELIC_CA_BUNDLE_PATH=/certs/ca.crt` (or `SSL_CERT_FILE`) | Per vendor docs, not validated |
| Go APM agent | `NEW_RELIC_HOST=<hostname>` | `SSL_CERT_FILE=/certs/ca.crt` (Linux) | Per vendor docs, not validated |
| Java APM agent | `NEW_RELIC_HOST=<hostname>` (or `host:` in `newrelic.yml`) | Import the CA into the JVM trust store (`keytool -importcert`) and pass `-Djavax.net.ssl.trustStore=...`; there is no file-path variable | Per vendor docs, not validated |
| .NET APM agent | `NEW_RELIC_HOST=<hostname>` | Install the CA in the OS trust store of the image | Per vendor docs, not validated |
| OpenTelemetry SDKs | `OTEL_EXPORTER_OTLP_ENDPOINT=https://<hostname>` | `OTEL_EXPORTER_OTLP_CERTIFICATE=/certs/ca.crt` | OTel specification, not validated here |

A New Relic APM agent connects to the gateway the same way it connects to New Relic: a `preconnect` call, then `connect`. The gateway answers `preconnect` with its own name, so the agent stays on the gateway for the rest of the session.

## 4. Things that catch people

- **Restart the sender after any CA change.** Runtimes read the trust file at startup. After a root CA rotation, or after the `pcg-ca-bundle` Secret is rewritten, restart the pods (Node.js: confirmed). Until then the agent keeps the old trust and fails with a certificate error.
- **Recreating the TLS Secret causes about a minute of outage** while the proxy or Application Gateway picks the new certificate up. Prefer letting cert-manager renew it.
- **Quote the API key header** when you test with `telemetrygen` or `curl`: `--otlp-header api-key="$(KEY)"`. An unquoted value splits on spaces and can print the key into logs.
- **A hostname outside the private zone does not resolve.** If the sender runs outside the networks linked to the private DNS zone, name resolution fails before TLS is ever tried.
- **Public CA certificates need no trust setting.** If you brought a certificate from a public CA (bring-your-own, not covered by the modules), skip section 2.

## 5. Quick check

From inside the sender's network, confirm the name resolves and the certificate verifies before debugging the agent:

```bash
curl --cacert /certs/ca.crt -sS -o /dev/null -w '%{http_code}\n' https://YOUR_GATEWAY_HOSTNAME/
```

A TLS error here is a trust or hostname problem. A response (even a 4xx) means trust and DNS are right and the problem is in the agent's configuration.
