# Kubernetes OIDC (Authentik)

Cluster administrators log in to the Kubernetes API server with Authentik. This chart binds the Authentik group
`kubernetes-admins` to `cluster-admin`. The API server trusts Authentik through the `KubeAuthenticationConfig` document
in [`talos/controlplane.yaml`](../../../talos/controlplane.yaml).

| Setting       | Value                                                     |
|---------------|-----------------------------------------------------------|
| Issuer        | `https://authentik.feddema.dev/application/o/kubernetes/` |
| Client ID     | `kubernetes`                                              |
| Username      | `oidc:<sub>` (Authentik hashed user ID)                   |
| Groups        | `oidc:<authentik group>`                                  |
| Admin group   | `kubernetes-admins` → `cluster-admin`                     |

Email and username are added to the audit log as `feddema.dev/email` and `feddema.dev/username` extras. They are not used
for authorization because users can change them.

## Authentik setup

1. **Directory → Groups**: create `kubernetes-admins` and add the cluster administrators.
2. **Applications → Providers → Create → OAuth2/OpenID Provider** named `Kubernetes`:
   - Authorization flow: a flow that enforces MFA.
   - Client type: **Public**.
   - Client ID: `kubernetes`.
   - Redirect URIs: Strict `http://localhost:8000` and Strict `http://localhost:18000`.
   - Signing key: `authentik Self-signed Certificate` (required; the API server only accepts asymmetric signatures).
   - Advanced: access token validity `minutes=10`, refresh token validity `hours=12`, scopes `openid`, `email`,
     `profile`, `offline_access`, subject mode hashed user ID, include claims in id_token enabled, and issuer mode per
     provider. Refresh tokens rotate, so the 12 hour validity limits idle sessions, not active ones; see
     [Revoke an OIDC session](../../../docs/operations.md#revoke-an-oidc-session).
3. **Applications → Create**: slug `kubernetes`, provider `Kubernetes`. Bind the `kubernetes-admins` group so only its
   members can get a token.

Anyone who can change `kubernetes-admins` membership or the provider signing key effectively has cluster-admin. Keep
Authentik administrator access restricted and protected with MFA.

## Usage

Client login and break-glass admin access when Authentik is unavailable are described in
[`docs/operations.md`](../../../docs/operations.md#kubernetes-api-access).
