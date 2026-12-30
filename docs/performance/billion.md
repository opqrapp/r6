# 대용량 평문을 한 번에 256행씩 처리하기

[실측 보고서](../../output/speed-billion/report.md)와 [측정 코드](../../script/performance/pages)를 함께 남겼다. 일반 워크스페이스 문서와 대용량 평문은 저장 방식이 다르다.

현재 Mac 앱은 [대용량 평문 창](../../apps/desktop/BloodUI/README.md#대용량-평문-열기)에서 행 수 변경과 사본 동기화를 지원한다. [Mac 앱 저장소 측정](../../output/macpages/report.md)에 이 경로의 결과를 기록했다. 아래 내용은 초기 독립 도구에 한정한다.

## 저장과 편집

로컬 SQLite 파일 하나에 256행씩 묶어서 저장한다. 블록마다 공통 접두어와 나머지 문자열을 저장한다. 접두어가 없어도 동작한다. 형식은 UTF-8 평문이다. 줄 구분은 LF 또는 CRLF이며, 마지막 개행은 앞 행의 끝이다. 빈 파일과 허용되지 않는 제어 문자는 거부한다. 블록 한 개를 풀었을 때 최대 4 MiB까지 허용한다. 이 실험 형식은 독립 실행 도구에서 사용한다. 기존 앱의 파일 열기, 워크스페이스, 동기화, 서식 및 트리 편집에는 연결하지 않았다.

행 번호에서 정수 기본 키를 바로 구한다. 그 블록만 읽어 Blood 편집기에 넘기고 다른 블록으로 이동하면 해제한다. 편집 시 기존 값을 확인하고 SQLite UPDATE 조건에 원본 블록을 포함한다. 행 개수나 계층이 바뀌면 저장을 거부한다. 현재는 텍스트만 영구 저장한다. 구조 변경을 저장하려면 뒤쪽 모든 행 번호를 갱신하는 비용을 피하도록 블록별 행 수와 누적 개수를 관리해야 한다.

프로젝트 루트에서 아래 예제를 실행하면 임시 디렉터리에 새 파일을 만든다. 기존 파일은 덮어쓰지 않는다. 행 번호는 1부터 시작한다.

```sh
fnox exec -- script/performance/pages/build.sh
dir=$(mktemp -d)
printf '첫 행\n둘째 행\n' > "$dir/example.txt"
python3 script/performance/pages/import_text.py "$dir/example.txt" "$dir/example.sqlite"
.build/pages/text "$dir/example.sqlite" 2
.build/pages/text "$dir/example.sqlite" 2 '둘째 행' '변경한 둘째 행'
.build/pages/text "$dir/example.sqlite" 2
```

## 10억 행 재현

파일 생성에는 약 15 GiB의 여유 공간이 필요하다. 원본 69264ddd는 별도 읽기 어댑터로 같은 SQLite 블록을 모델에 전달한다. 기존 앱에서 이 파일을 직접 열 수는 없다. 원본 Git 객체와 해당 Blood 도구 버전이 로컬에 있어야 한다.

```sh
fnox exec -- script/performance/pages/build.sh
mkdir -p .build/rebench
.build/pages/fixture .build/rebench/small.sqlite 40
/usr/bin/time -l .build/pages/fixture .build/rebench/billion.sqlite 3906250
/usr/bin/time -l .build/pages/verify .build/rebench/billion.sqlite
.build/pages/probe .build/rebench/billion.sqlite > .build/page-samples.csv
.build/pages/probe .build/rebench/billion.sqlite layout > .build/page-layout.log
fnox exec -- bash output/speed-billion/legacy/pairs.sh
(cd output/speed-billion && python3 pairs.py)
fnox exec -- bash output/speed-billion/legacy/run.sh > .build/full-model.csv
```

`pairs.sh`는 결과 디렉터리의 pairs 파일을 갱신한다. 전체 검증은 모든 접두어, 각 행의 10자리 숫자, 줄 구분, 누락·중복·순서를 검사한다. 생성·순차 검증에는 SQLite C API를 쓴다. 각 버전의 편집기는 1,000곳을 골라 블록을 복원하고 첫 행 끝에서 Return을 처리한다. 분할된 행 개수와 빈 행, 원래 블록 양 끝의 ID와 본문을 검사한다. 별도 3회는 첫·중간·마지막 블록의 경계 검사다. 선택 실행 옵션 layout은 편집 직후 CoreText로 너비 480pt, 높이 1,380pt까지 배치한다. 네이티브 창, 프레임 표시 및 디스크 저장은 이 구간에서 제외한다.
