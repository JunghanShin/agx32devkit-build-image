# agx32devkit-build-image

Jetson AGX Orin Developer Kit에 설치할 **플래시 이미지를 만드는** 스크립트입니다. 보드에 쓰지는 않습니다. 쓰기는 [agx32devkit-flash-image](https://github.com/JunghanShin/agx32devkit-flash-image)가 합니다.

A603 + Orin NX로 본격 개발하기 전에 AGX Orin devkit에서 기능을 먼저 확인하는 용도입니다. [a603-build-image](https://github.com/JunghanShin/a603-build-image)와 구조가 같고, JetPack 버전과 패키지 목록(`jetpack-6.2.list`)도 같습니다.

```text
agx32devkit-build-image.sh   (보드 없이, 오래 걸림)
  다운로드 → 압축 해제 → NVIDIA 바이너리 적용
  → JetPack 런타임·개발 패키지 → 언어·시간대·키보드 → CAN → 기본 사용자 → 이미지 생성
        │ 작업 폴더/Linux_for_Tegra/tools/kernel_flash/images/, agx-image.info
        ▼
agx32devkit-flash-image.sh   (보드 리커버리 모드, USB 연결)
```

## A603 이미지와 비교

| 항목 | A603 | AGX devkit |
|---|---|---|
| 모듈 | Orin NX | AGX Orin 32GB devkit(P3701-0000) |
| JetPack | 6.2 (L4T 36.4.3) | **같음** |
| 호스트 이름 | `jetson-a603` | `jetson-agx` |
| JetPack 패키지, 사용자, 언어, 시간대 | `jetpack-6.2.list`, `dev`/`roqkf` | **같음** |
| 캐리어 패치 | Seeed `603_jp62` (직접 다운로드) | 없음 (NVIDIA 기본 보드) |
| L4T 대상 이름 | `jetson-orin-nano-devkit-super` | `jetson-agx-orin-devkit` |
| 루트 파일 시스템 | NVMe | NVMe(기본) 또는 내장 eMMC |
| 부팅 순서 | 기본값 | 설치한 저장 장치를 우선(`BootOrderNvme`/`BootOrderEmmc`) |
| CAN | can0, 트랜시버 내장 | can0, **외부 트랜시버 필요** (40핀 헤더) |
| 리커버리 진입 | W7 3–4번 쇼트 | Force Recovery 버튼 |

부팅 순서를 지정하는 이유: AGX에는 eMMC가 있어서, NVMe에 설치해도 eMMC에 남은 예전 시스템으로 부팅되는 사례가 있습니다([NVIDIA 포럼](https://forums.developer.nvidia.com/t/372074)).

## 빠른 시작

**x86_64 Ubuntu 22.04**(PC 또는 가상 머신)에서 실행합니다. 디스크 여유 공간은 약 50GB가 필요합니다. 가상 머신 USB 설정은 [holybro-build-image README](https://github.com/JunghanShin/holybro-build-image#가상-머신-virtualbox-vmware)와 같습니다.

### 0. 내려받기 (처음 한 번)

```bash
sudo apt update
```
```bash
sudo apt install -y git
```
```bash
cd ~ && git clone https://github.com/JunghanShin/agx32devkit-build-image.git
```
```bash
cd ~ && git clone https://github.com/JunghanShin/agx32devkit-flash-image.git
```

이미 받아 두었으면 최신으로 맞춥니다.

```bash
git -C ~/agx32devkit-build-image pull
```
```bash
git -C ~/agx32devkit-flash-image pull
```

### 1. 모듈 확인

이 저장소는 **32GB devkit** 기준입니다. 64GB는 이미지가 달라서 `--module 64`를 붙여야 합니다. 지금 켜지는 devkit이면 보드에서 확인합니다.

```bash
free -h
```
```bash
grep TNSPEC /etc/nv_boot_control.conf
```

- 메모리가 약 30Gi면 32GB, 약 61Gi면 64GB입니다.
- `TNSPEC`은 `BOARDID-FAB-BOARDSKU-BOARDREV` 순서입니다. FAB이 `500`이 아니면 이미지를 만들 때 `FAB=<값>`을 앞에 붙입니다.

### 2. 이미지 생성 (보드 연결 안 함)

NVMe SSD에 설치(권장, A603과 같은 구성):

```bash
~/agx32devkit-build-image/agx32devkit-build-image.sh -w ~/agx-work
```

SSD 없이 내장 eMMC에 설치:

```bash
~/agx32devkit-build-image/agx32devkit-build-image.sh -w ~/agx-work --storage emmc
```

NVIDIA BSP(약 0.7GB), 루트 파일 시스템(약 1.8GB), JetPack 패키지(수 GB)는 스크립트가 받습니다. A603과 달리 직접 받을 파일은 없습니다. 중간에 `sudo` 비밀번호를 묻고, 1~2시간 이상 걸릴 수 있습니다. `Images are ready`가 나오면 끝입니다.

### 3. 리커버리 모드

1. 전원을 끕니다. NVMe에 설치하면 SSD를 M.2 Key M 슬롯에 미리 꽂습니다.
2. **40핀 헤더 옆 USB-C 포트**를 PC와 연결합니다.
3. **Force Recovery** 버튼을 누른 채 **Power** 버튼을 눌렀다 떼고, Force Recovery를 뗍니다.
4. `0955:7023`이 `480M`으로 보이는지 확인합니다.
   ```bash
   lsusb | grep 0955
   ```
   ```bash
   lsusb -t
   ```

### 4. 보드에 쓰기

```bash
~/agx32devkit-flash-image/agx32devkit-flash-image.sh -w ~/agx-work
```

### 5. 첫 부팅과 확인

```bash
ssh dev@192.168.55.1
```

비밀번호는 `roqkf`입니다. 같은 네트워크에 있으면 `ssh dev@jetson-agx.local`이나 DHCP로 받은 IP로도 접속합니다. 보드에서 아래를 확인합니다.

```bash
findmnt /
```
```bash
dpkg-query -W nvidia-jetpack-runtime nvidia-jetpack-dev
```
```bash
can-setup
```

- `/`가 NVMe 설치면 `/dev/nvme0n1p1`, eMMC 설치면 `/dev/mmcblk0p1`이어야 합니다.
- JetPack 두 패키지는 `6.2+b77`이어야 합니다.

## CAN

devkit에는 CAN 트랜시버가 없습니다. 3.3V 트랜시버(NVIDIA 권장: Waveshare SN65HVD230)를 40핀 헤더 J30에 연결합니다.

| 신호 | J30 핀 | 트랜시버 |
|---|---|---|
| CAN0_DIN | 29 | RX |
| CAN0_DOUT | 31 | TX |
| 전원 | 3.3V, GND | VCC, GND |

명령은 A603 이미지와 같습니다(`can-setup`, `sudo can-setup on|off|bitrate N`). 설정은 `/etc/default/can-setup`에 있습니다. A603에는 can0 하나뿐이라 can0만 켭니다. can1을 쓰는 값은 그 파일의 주석에 있습니다. 트랜시버를 연결하지 않았으면 `sudo can-setup off`로 끕니다.

## 성능 모드

AGX Orin의 기본 전력 모드는 **30W**입니다. 풀성능으로 검증하려면 보드에서 직접 풀어야 합니다.

```bash
sudo nvpmodel -m 0
```
```bash
sudo jetson_clocks
```

- `nvpmodel -m 0`은 제한 없는 MAXN 모드이고, 재부팅해도 유지됩니다. 재부팅하겠냐고 물으면 `YES`를 입력합니다.
- `jetson_clocks`는 클록을 최대로 고정하며, 재부팅하면 풀립니다. 실행한 뒤 전력 모드를 바꾸려면 재부팅해야 합니다.
- 측정값에는 전력 모드를 같이 적습니다. 현재 모드는 `sudo nvpmodel -q`로 봅니다.

NVIDIA는 devkit을 Orin NX 16GB 성능으로 제한하는 [에뮬레이션 설정](https://docs.nvidia.com/jetson/archives/r36.4.3/DeveloperGuide/SD/EmulationSupport.html)(`jetson-agx-orin-devkit-as-nx-16gb`)도 제공합니다. A603으로 옮기기 전에 성능이 모자랄지 미리 볼 수 있습니다. 문서에는 32GB devkit 모듈(P3701-0000) 기준으로만 적혀 있고, [Orin NX super 모드는 지원하지 않습니다](https://forums.developer.nvidia.com/t/321457). A603 이미지는 super 설정이라 실제보다 낮게 나올 수 있습니다. 이 스크립트에는 아직 이 설정을 고르는 옵션이 없습니다.

## A603으로 옮길 때

순서: **AGX 풀성능에서 기능 확인 → A603 포팅 → A603 최적화**. 포팅과 최적화는 별개 단계로 보고, 최적화해도 부족하면 모듈 업그레이드를 검토합니다.

| 그대로 옮길 수 있음 | A603에서 다시 확인 |
|---|---|
| 프로그램 소스와 빌드 방법. `a603-dev-env`로 빌드한 실행 파일도 같은 라이브러리를 씀 | 처리 속도, 지연, 메모리 사용량, 발열 (AGX가 더 고성능) |
| CUDA, TensorRT, VPI, OpenCV를 쓰는 코드 | **TensorRT 엔진 파일**: AGX에서 만든 것을 복사하지 말고 ONNX에서 다시 생성 |
| can0을 쓰는 코드와 `can-setup` 사용법 | CAN 배선, 핀 설정, 디바이스 트리 |
| 네트워크, 서비스, 배포 스크립트 | 카메라, UART, GPIO, I2C 등 커넥터와 장치 번호 |

## 옵션

| 옵션 | 설명 |
|---|---|
| `--module 32\|64` | devkit 메모리 크기 (기본 `32`) |
| `--storage nvme\|emmc` | 루트 파일 시스템 위치 (기본 `nvme`). `nvme`는 eMMC를 건드리지 않음 |
| `-w 폴더` | 작업 폴더 (기본: `WORK_DIR`, 없으면 현재 폴더) |
| `--force` | 기존 이미지를 지우고 다시 생성. 모듈이나 저장 위치를 바꿀 때도 사용 |
| `--with-board` | 리커버리 모드 보드에서 식별값을 읽으며 생성 (보드에 쓰지 않음) |

| 환경 변수 | 64GB | 32GB |
|---|---|---|
| `BOARDID` / `FAB` | `3701` / `500` | `3701` / `500` |
| `BOARDSKU` / `BOARDREV` | `0005` / `R.0` | `0000` / `M.0` |
| `CHIP_SKU` | `00:00:00:D0` | `00:00:00:D0` |
| `RAMCODE_ID` | `00:00:00:03` | `00:00:00:00` |

식별값은 [NVIDIA 포럼](https://forums.developer.nvidia.com/t/278977)에 올라온 실제 devkit 값입니다. NVIDIA 답변에 따르면 BOARDSKU와 FAB은 맞아야 하고 BOARDREV는 영향이 없습니다. `JETSON_USER`, `JETSON_PASSWORD`, `JETSON_TIMEZONE`, `CAN_BITRATE`는 A603과 같고, `JETSON_HOSTNAME`은 `jetson-agx`입니다.

## 문제 해결

| 증상 | 조치 |
|---|---|
| `Missing in the BSP: ...` | BSP 압축이 덜 풀렸습니다. 작업 폴더의 `Linux_for_Tegra`를 지우고 다시 실행합니다. |
| 플래시는 성공했는데 부팅이 안 됨 | 모듈 크기나 FAB이 다를 수 있습니다. `--with-board --force`로 다시 만들어 출력된 값을 확인합니다. |
| 예전 시스템으로 부팅됨 | 부팅 화면에서 ESC → Boot Manager에서 설치한 장치를 고릅니다. |
| `jetson-agx.local`을 찾지 못함 | PC와 보드가 같은 네트워크여야 합니다. Windows는 따로 설치할 것이 없고, Ubuntu PC는 `libnss-mdns`가 필요합니다. 그래도 안 되면 IP로 접속합니다. |
| `ssh`에서 `REMOTE HOST IDENTIFICATION HAS CHANGED` | 다시 플래시하거나 다른 Jetson으로 바꾸면 나옵니다. PC에서 `ssh-keygen -R 192.168.55.1`을 실행하고 다시 접속합니다. |
| 런타임 설치 중 `exec format error` | `sudo systemctl restart systemd-binfmt` 후 다시 실행합니다. |

로그는 작업 폴더의 `build-image.log`입니다.

## 상태

- 2026-12-23 AGX Orin 32GB devkit에서 이미지 생성, NVMe 플래시, 부팅까지 확인했습니다.
  - 루트 파일 시스템 `/dev/nvme0n1p1`, 메모리 29Gi, 실패한 서비스 없음
  - `nvidia-l4t-core` 36.4.3, `nvidia-jetpack-runtime`과 `nvidia-jetpack-dev` 6.2+b77
  - USB 접속(`192.168.55.1`)과 기본 사용자 로그인
- 위 확인 뒤에 기본 호스트 이름 `jetson-agx`와 `avahi-daemon`을 추가했습니다. 이 수정은 모형 시험만 했습니다.
- 아직 확인하지 않은 것: CAN 통신(외부 트랜시버 필요), eMMC 설치(`--storage emmc`), 64GB 모듈, `--with-board`.
