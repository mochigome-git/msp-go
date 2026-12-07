# CI/CD: tests, images and releases

Workflow: [`.github/workflows/ci.yml`](../.github/workflows/ci.yml).
Dependency updates: [`.github/dependabot.yml`](../.github/dependabot.yml).
This mirrors the setup in gopub-edge.

## One version line: the GitHub tag

The image version now **is** the GitHub tag. Before this, images were built by
hand with `script/deploy-ecr.sh`, which bumped `APP_VERSION` in a local `.env`,
so the image (`gomsp-edge:v1.0.8`) and the GitHub tags (`v1.4.0`) drifted
apart. From now on:

- Release = push a `vX.Y.Z` tag. CI builds and pushes `gomsp-edge:vX.Y.Z`.
- The newest GitHub tag is `v1.4.0` and `main` has commits since then, so the
  **first CI release should be `v1.4.1`**. Because 1.4.1 > 1.0.8, `:latest`
  and `:stable` move forward cleanly.
- The old `2.x.ecs` tags do not start with `v` and are ignored by CI.

```bash
git checkout main && git pull
git tag v1.4.1
git push origin v1.4.1
```

## What runs when

| Event | Checks | Image built | Pushed to `public.ecr.aws/pixelsofts/gomsp-edge` |
|---|---|---|---|
| Push to any branch, or a PR | `gofmt`, `go vet`, `go test -race`, `govulncheck` | amd64 + arm64, not pushed | nothing |
| Push to `main` | yes | yes | `:sha-<7 char sha>` and the moving `:edge` |
| Push a git tag `v1.2.3` | yes | yes | `:v1.2.3`, the moving `:v1.2`, `:stable`, `:latest` |
| Push a pre-release tag `v1.2.3-rc1` | yes | yes | `:v1.2.3-rc1` only |

The Go toolchain in CI is read from the `FROM golang:<version>` line in the
`Dockerfile`, so when Dependabot bumps the base image, CI tests with the same
Go that ships. The image's `APP_VERSION` env is `1.4.1` for a tag build and
`edge-<sha>` for a `main` build (informational; the binary does not read it).

### Which tag should a device run?

| Device runs | It gets |
|---|---|
| `:stable` (or `:latest`) | every new release, when you push a `v*` tag |
| `:v1.4` | patch releases of 1.4 only, never 1.5 |
| `:v1.4.1` | exactly that build, forever |
| `:edge` | every commit on `main` (test devices only) |

A moving tag only takes effect when the device pulls again, for example with a
cron job: `docker compose pull -q && docker compose up -d`. See gopub-edge's
`docs/ci-cd.md` for the full device recipe.

## Module path note (Go library users)

`v1.4.0` moved `pkg/plc` to `pkg/plc/mitsubishi` without a major version bump.
Go modules treat that as breaking for importers (such as gopub-edge) that used
the old package path, but the module path stays `github.com/mochigome-git/msp-go`
for now. Keep breaking API moves for a future `v2` (module path `/v2`).

## One-time AWS setup (OIDC, no access keys)

Do this in the AWS account that owns the `pixelsofts` ECR Public alias.
Replace `<ACCOUNT_ID>` with that account's ID. The GitHub OIDC identity
provider already exists there (created for gopub-edge), so skip that step.

### 1. Create the role `msp-go-github-ci`

`trust.json`: only `main` and `v*` tags of this repo can assume it, so PRs and
other branches can never push images.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::<ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        },
        "StringLike": {
          "token.actions.githubusercontent.com:sub": [
            "repo:mochigome-git/msp-go:ref:refs/heads/main",
            "repo:mochigome-git/msp-go:ref:refs/tags/v*"
          ]
        }
      }
    }
  ]
}
```

`ecr-public-push.json`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "Login",
      "Effect": "Allow",
      "Action": ["ecr-public:GetAuthorizationToken", "sts:GetServiceBearerToken"],
      "Resource": "*"
    },
    {
      "Sid": "PushAndPrune",
      "Effect": "Allow",
      "Action": [
        "ecr-public:BatchCheckLayerAvailability",
        "ecr-public:InitiateLayerUpload",
        "ecr-public:UploadLayerPart",
        "ecr-public:CompleteLayerUpload",
        "ecr-public:PutImage",
        "ecr-public:DescribeImages",
        "ecr-public:DescribeRepositories",
        "ecr-public:BatchDeleteImage"
      ],
      "Resource": "arn:aws:ecr-public::<ACCOUNT_ID>:repository/gomsp-edge"
    }
  ]
}
```

```bash
aws iam create-role --role-name msp-go-github-ci \
  --assume-role-policy-document file://trust.json
aws iam put-role-policy --role-name msp-go-github-ci \
  --policy-name ecr-public-push --policy-document file://ecr-public-push.json
```

(Alternative: reuse `gopub-edge-github-ci` by adding the two `msp-go` `sub`
lines to its trust policy and `repository/gomsp-edge` to its `Resource`. A
separate role keeps each repo able to push only its own image.)

### 2. Tell GitHub which role to use

msp-go repo → Settings → Secrets and variables → Actions → **Variables** →
New repository variable:

- Name: `AWS_ROLE_ARN`
- Value: `arn:aws:iam::<ACCOUNT_ID>:role/msp-go-github-ci`

## Cleaning up old images

ECR Public has no lifecycle policies, so after each push to `main` the workflow
deletes `sha-*` images beyond the newest 20 (`KEEP_SHA_IMAGES`). An image that
also carries `edge`, `stable`, `latest` or any `v*` tag is never deleted.
Old hand-built images such as `v1.0.8` are left alone; delete them in the
console once devices have moved to the new tags.

## The old scripts

`script/deploy-ecr.sh` and `script/push-to-ecr-public.sh` still work for a
manual build, but they bump `APP_VERSION` in `.env` and would bring back a
second version line. Prefer pushing a `v*` tag. If you must build by hand, set
`APP_VERSION` in `.env` to the GitHub tag you are releasing first.
