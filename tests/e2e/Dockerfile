# AWS Emulator (https://github.com/aws/aws-emulator) image for the e2e tests.
# AWS does not publish an image, so this follows the Dockerfile from
# https://docs.aws.amazon.com/emulator/latest/userguide/getting-started-docker.html
# with a pinned version. scripts/aws-emulator-e2e-test builds it.
FROM public.ecr.aws/amazonlinux/amazonlinux:2023-minimal

ARG AWS_EMULATOR_VERSION
ARG TARGETARCH

RUN case "${TARGETARCH}" in \
      amd64) rpm_arch=x86_64 ;; \
      arm64) rpm_arch=aarch64 ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac \
    && curl -fsSLo /tmp/aws-emulator.rpm "https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/aws-emulator-${AWS_EMULATOR_VERSION}-1-${rpm_arch}.rpm" \
    && rpm -i /tmp/aws-emulator.rpm \
    && rm /tmp/aws-emulator.rpm

ENV EMULATOR_BIND_ADDRESS=0.0.0.0 EMULATOR_TELEMETRY=off
ENTRYPOINT ["aws-emulator"]
