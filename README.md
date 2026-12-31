# Isolated Vaults

담보를 맡기고 돈을 빌리거나, 돈을 맡기고 이자를 받는 격리형 대출 프로토콜입니다.
시장마다 금고(ERC-4626)가 따로 있어서, 한 시장에서 손실이 나도 다른 시장의 예치금은 줄지 않습니다.

**데모**: https://isolated-vaults.pages.dev (Sepolia 테스트넷)

## 담보 대출 구조

```mermaid
flowchart LR
    L([예치자]) -- 돈을 맡김 --> V[vault]
    V -- 이자 --> L
    B([대출자]) -- 담보를 맡김 --> V
    V -- 돈을 빌려줌 --> B
    Q([청산자]) -- 빚을 대신 갚음 --> V
    V -- 담보를 싸게 넘김 --> Q
```

- **대출**: 담보 가치의 정해진 비율까지만 빌릴 수 있습니다. WETH는 86%라서 100만 원어치를 맡기면 86만 원까지 빌립니다.
- **청산**: 담보 가격이 떨어져 빚이 이 비율을 넘으면, 누구나 빚을 대신 갚고 담보를 싸게 가져갈 수 있습니다.
- **손실**: 담보를 다 넘겨도 못 갚은 빚은 준비금이 먼저 메우고, 모자라면 그 vault의 예치자가 나눠 집니다.

## vault 구조

담보 하나에 vault 하나입니다. 가격을 읽는 오라클도 따로 둡니다.

```mermaid
flowchart TB
    F[MarketFactory<br/>승인된 값으로만 생성]
    F --> A
    F --> B
    F --> C
    subgraph A [WETH vault]
        A1[예치금, 담보<br/>준비금] --- A2[ETH 오라클]
    end
    subgraph B [금 vault]
        B1[예치금, 담보<br/>준비금] --- B2[금 오라클]
    end
    subgraph C [주식 vault]
        C1[예치금, 담보<br/>준비금] --- C2[주식 오라클]
    end
```

- **격리**: 금 가격이 폭락해도 손실은 금 vault 안에서만 생깁니다.
- **불변**: 담보, 오라클, 금리 모델, 비율은 만들 때 정해지고 바뀌지 않습니다. vault에는 관리자 기능이 없습니다.
- **관리자**: 새 vault에 쓸 오라클, 금리 모델, 비율을 승인합니다.

## 고려한 공격 표면

컨트랙트 코드뿐 아니라 개발자 노트북, 배포, 가격까지, 예치금이 빠져나갈 수 있는 경로마다 방어를 설계했습니다.

```mermaid
flowchart LR
    subgraph S4 [컨트랙트 쪽]
        E[재진입, 기부<br/>플래시론<br/>청산 방해]
    end
    subgraph S3 [시장 쪽]
        M[담보 폭락] --> X[담보보다 큰 빚]
        O[틀린 가격] --> X
    end
    subgraph S2 [배포 쪽]
        G[GitHub<br/>라이브러리 변조] --> D[다른 코드로 배포]
    end
    subgraph S1 [관리자 쪽]
        P3[서명 화면 조작] --> R[가짜 오라클 신청]
        P2[서명 키 탈취] --> R
        P1[노트북 감염] --> K[배포 키 탈취]
    end
    E -- "공격 테스트<br/>불변식 테스트" --x T[(예치금)]
    X -- "가격 검사, 청산<br/>vault 격리" --x T
    D -- "commit hash 고정<br/>배포 코드 대조" --x T
    R -- "서명 3개 중 2개, hash 대조<br/>48시간 대기와 취소" --x T
    K -- "관리자 권한 제거" --x T
```

| 들어오는 곳 | 공격 | 방어 | 상태 |
|---|---|---|---|
| 개발자 노트북 | 배포 키를 훔쳐 가짜 오라클 승인 | [배포 키의 관리자 권한을 타임락으로 넘김](script/HandOverBase.sol) | 구현, 테스트 |
| 서명 키 | 키 하나로 변경 신청 | [Safe 서명 3개 중 2개](script/GovernanceBase.sol) | 구현, 테스트 |
| 서명 화면 | 화면과 다른 내용에 서명하게 함 | [승인 기록으로 SafeTxHash를 직접 계산해 대조](script/CheckSigning.s.sol) | 구현, 테스트 |
| 관리자 승인 | 키 2개로 가짜 오라클 신청 | [48시간 타임락, 별도 Safe로 취소](test/unit/governance/CancelChange.t.sol) | 구현, 테스트 |
| GitHub, 라이브러리 | 가져다 쓰는 코드 바꿔치기 | [commit hash로 고정](.github/workflows/ci.yml) | 적용 |
| 배포 | 다른 코드나 가격 피드로 배포 | [배포된 컨트랙트를 저장소와 대조](script/CheckDeployment.s.sol) | 적용 |
| 가격 | 오래됐거나 범위를 벗어난 가격 | [거래 거부](src/OracleAdapter.sol) | 적용 |
| 담보 | 담보 하나의 폭락 | [vault 격리](src/MarketFactory.sol) | 적용 |
| 컨트랙트 | 재진입, 기부, 플래시론, 청산 방해 | [공격 테스트](test/attack), [불변식 테스트](test/invariant) | 적용 |

### 아직 막지 못하는 것

- 승인되지 않은 변경을 자동으로 알리는 감시는 설계만 했습니다.
- Chainlink가 정상 범위 안에서 틀린 가격을 주면 거를 수 없습니다.
- 데모 웹사이트가 변조되는 경우는 다루지 않습니다.
- 배포하는 순간 몰래 저장한 값은 배포 코드 대조로 찾지 못합니다.
