# FlashWhisper 경쟁 제품 벤치마크

2026년 12월 23일 · FlashWhisper 0.9 (macOS) · `main` 기준 커밋 `ea208b1`

**다음 배포의 최우선 과제는 사용자가 고친 문장이 검색·복사·자막에 똑같이 반영되도록 하는 것이다.** 그다음에는 받아쓰기 실패 복구와 첫 전사 과정을 개선한다. 새 기능으로는 결정 사항을 클릭하면 원래 발언을 들을 수 있는 회의록을 추천한다.

한국어와 영어 제품명을 섞어 쓰는 Mac 사용자를 주요 사례로 삼았다. 경쟁 제품은 공식 기능·가격 문서와 공개 사용자 의견을 조사했다. FlashWhisper는 소스 검토와 예제 문자열을 넣은 Swift 실행으로 확인했다. 경쟁 앱에서 같은 음성을 녹음해 인식률이나 속도를 비교하지는 않았다. 우선순위는 오류의 영향, 사용자가 직접 복구할 수 있는지, 기존 기능을 얼마나 재사용할 수 있는지에 따른 제품 판단이다.

## 1. 비교 대상 7개

표의 가격은 조사 시점의 웹 표시가다. MacWhisper는 직접 배포판, 클로바노트는 개인용 기준이다. 통화와 결제 주기는 각 제품이 표시한 대로 적었다.

| 제품 | 비교할 기능과 가격 | FlashWhisper에 적용할 점 |
| --- | --- | --- |
| **Superwhisper** | 무료 로컬 Whisper 받아쓰기, Pro 월 $8.49 · 연 $84.99 · 영구 $249.99. 앱·웹사이트별 모드 전환, 실시간 회의 전사와 결정 사항·할 일 요약을 제공한다. [요금](https://superwhisper.com/docs/billing/plans) · [모드](https://superwhisper.com/docs/modes/modes) · [회의](https://superwhisper.com/docs/get-started/introduction) | 받아쓰기와 회의를 함께 쓰는 사용자에게 가장 직접적인 비교 대상이다. 앱을 바꿀 때마다 모델과 문장 형식을 다시 고르는 수고를 줄인다. |
| **MacWhisper** | 무료판과 Pro €64 일회 구매. 단어 전체만 바꾸는 옵션, 폴더 감시와 자동 내보내기, Markdown·VTT를 지원한다. [기능 및 요금](https://www.macwhisper.com/) · [교정 옵션](https://docs.macwhisper.com/article/37-find-and-replace-in-transcriptions) · [감시 폴더](https://docs.macwhisper.com/article/35-automatically-transcribing-files-in-watch-folders) | 한국어 조사와 복합어를 구분하는 교정 옵션을 제공한다. 이미 여러 파일을 받을 수 있으므로 일괄 저장을 먼저 붙인다. |
| **Wispr Flow** | 무료판과 Pro 월 $15 · 연 $144. 마지막 문장 붙여넣기, 보관된 오디오 재시도, 앱 종류별 문체 설정을 제공한다. [요금](https://docs.wisprflow.ai/articles/9559327591-flow-plans-and-what-s-included) · [복구](https://docs.wisprflow.ai/articles/2503460374) · [문체](https://docs.wisprflow.ai/articles/2368263928-how-to-setup-flow-styles) | 다른 앱에서 받아쓰다가 입력에 실패해도 현재 화면에서 바로 복구하게 한다. |
| **Handy** | 무료 오픈 소스. 처음 실행할 때 로컬 모델을 고르고 다운로드한다. 기록 개수를 0으로 설정하면 기록 자체를 끌 수 있다. [프로젝트](https://github.com/cjpais/Handy) · [첫 실행](https://handy.computer/docs) · [기록](https://handy.computer/docs/history) | 처음부터 사용 언어에 맞는 모델을 추천하고, 입력 후 무엇이 남는지 선택하게 한다. |
| **Apple 받아쓰기·메모** | macOS 기본 제공. 지원 기기와 언어에서 구두점 입력, 메모 녹음 전사와 본문 검색을 지원한다. Apple Intelligence 요약에는 추가 조건이 있다. [받아쓰기](https://support.apple.com/ko-kr/guide/mac-help/mh40695/mac) · [메모](https://support.apple.com/ko-kr/guide/notes/apdb5106e334/4.13/mac/27) | 긴 기록 안에서 원하는 단어를 찾고 해당 발언으로 이동하는 기능은 기본 기대치로 보는 편이 좋다. |
| **Granola** | Basic 무료, Business 월 $14/인. 무료로 회의 노트와 맞춤 템플릿을 제공하며, 녹음 파일을 보관하거나 기존 음성 파일을 가져오지는 않는다. [요금 및 기능](https://www.granola.ai/pricing) · [녹음 처리](https://docs.granola.ai/help-center/taking-notes/transcription) | FlashWhisper의 기존 파일 가져오기와 구간 재생을 살려, 과거 녹음에서도 회의록의 근거를 확인하게 한다. |
| **네이버 클로바노트** | 개인용은 녹음·업로드 1회당 최대 180분. 한국어 AI 요약에서 할 일과 시간대별 요약을 제공한다. 북마크, 발언자·키워드 검색과 일괄 교정도 지원한다. [사용 한도](https://help.naver.com/service/24269/contents/12814?lang=ko&osType=COMMONOS) · [요약](https://help.naver.com/service/24269/contents/20568?lang=ko&osType=PC) · [탐색](https://help.naver.com/service/24269/contents/12842?lang=ko&osType=PC) | 회의 중 표시한 지점과 회의 후 정리한 내용을 시간으로 연결한다. 한 번 고친 이름을 같은 문서 전체에 반영할 수 있게 한다. |

**기존 강점**은 [5개 로컬 엔진](../FlashWhisper/Transcription/SpeechModelManager.swift#L482), [여러 파일 가져오기](../FlashWhisper/ContentView.swift#L51), [중단된 녹음 복구](../FlashWhisper/Meetings/MeetingController.swift#L244), [캘린더에서 회의 참여와 녹음](../FlashWhisper/Meetings/MeetingController.swift#L446), [화자 편집과 구간 재생](../FlashWhisper/Transcription/RecordingTranscript.swift#L150)을 한 앱에서 쓸 수 있다는 점이다. [Handy](https://handy.computer/docs)는 무료 로컬 받아쓰기를, [Superwhisper](https://superwhisper.com/meetings)는 오프라인 회의 처리를 제공한다. FlashWhisper를 소개할 때는 같은 고유명사가 받아쓰기부터 회의록과 자막까지 정확히 유지되는 과정을 직접 보여 주는 것이 좋다.

## 2. 직접 재현한 한국어 문제

Swift 6.4.2에서 앱의 사전 치환, 구간 편집, 복사 문자열 생성, TXT·SRT 변환 코드를 실행했다. 저장소는 메모리 객체로 대체하고 음성 인식 결과는 예문으로 고정했다. 아래 결과는 전사 후 처리에서 발생했다.

| 입력과 조작 | 현재 결과 | 수정 후 확인 기준 |
| --- | --- | --- |
| `할수 있습니다.`를 화자 라벨 없는 한 구간에서 `할 수 있습니다.`로 수정 | 구간과 TXT에는 수정이 남는다. 전체 본문과 복사 결과는 `할수 있습니다.`이며 `할 수` 검색도 실패한다. | 띄어쓰기만 바꿔도 본문·검색·복사·저장 파일이 일치한다. 줄바꿈으로 구간만 나눌 때는 원문 띄어쓰기를 보존한다. |
| `노션 → Notion`을 등록하고 `노션에서 확인`과 `이노션 캠페인`을 입력 | 앞 문장은 `Notion에서 확인`으로 잘 바뀐다. 뒤 문장도 `이Notion 캠페인`으로 바뀐다. | 기본값에서는 `노션` 뒤에 조사 `에서`가 붙어도 교정하고, 별개 고유명사인 `이노션`은 보존한다. 단어 안쪽까지 바꾸는 규칙은 사용자가 선택할 수 있게 한다. |
| `플래시 위스퍼 → FlashWhisper`를 등록하고 연속 구간을 `플래시`와 `위스퍼를 테스트합니다.`로 분리 | 본문은 `FlashWhisper를 테스트합니다.`로 바뀐다. TXT와 SRT에는 한글 두 조각이 남는다. 같은 구간에 두 단어가 들어가면 정상이다. | 같은 발화 안에서는 교정 결과를 한 번 정하고 모든 출력에 반영한다. 화자가 바뀌는 경계에서 두 사람의 말을 합치지 않는다. |

원인은 세 곳에서 확인할 수 있다.

- [구간 편집](../FlashWhisper/Import/SegmentEditing.swift#L59)은 모든 공백을 제외하고 변경 여부를 판정한다. [화자 없는 복사](../FlashWhisper/Data/SavedTranscript.swift#L32)와 [목록 검색](../FlashWhisper/Home/RecordingEntries.swift#L37)은 별도로 저장된 본문을 읽는다.
- [사전의 단어 경계](../FlashWhisper/Vocabulary/VocabularyReplacer.swift#L116)는 한국어 조사를 처리하기 위해 한글 양쪽의 경계 검사를 생략한다. 새 규칙을 저장할 때 예문과 변경될 부분을 미리 보여 주면 오치환을 줄일 수 있다.
- [전사 결과 저장](../FlashWhisper/Import/FileImportController.swift#L405)에서 전체 문자열과 [시간 구간](../FlashWhisper/Vocabulary/VocabularyReplacer.swift#L65)을 따로 치환한다. [TXT와 SRT](../FlashWhisper/Import/TranscriptExporter.swift#L100)는 구간이 있으면 구간 텍스트를 쓴다. 하나의 교정 결과에 시간 범위를 연결하고, 그 결과로 본문과 내보내기 내용을 함께 갱신하는 편이 안전하다.

## 3. 권장 개발 순서

### 다음 배포에서 먼저 해결할 일

| 순서 | 현재 사용자가 겪을 수 있는 문제 | 제안과 완료 기준 |
| --- | --- | --- |
| **1. 교정 일관성** | 같은 기록을 복사하거나 내보낼 때 결과가 달라진다. | 위 세 사례를 회귀 테스트로 고정한다. 한글 조사, 영어 단어 일부, 구간 분할·병합, 서로 다른 화자를 함께 검사한다. |
| **2. 받아쓰기 복구** | [대상 앱이 바뀌면 입력을 생략](../FlashWhisper/Dictation/DictationController.swift#L177)한다. [붙여넣기 함수](../FlashWhisper/Dictation/TextInserter.swift#L34)는 키 이벤트를 보낸 뒤 실제 입력 여부까지 확인하지 못한다. 전사 호출에서 오류가 나면 [오디오 저장 단계](../FlashWhisper/Dictation/DictationController.swift#L202)까지 도달하지 못한다. | ‘마지막 받아쓰기 붙여넣기’ 단축키와 ‘복사’ 안내를 제공한다. 입력 대상이 불확실할 때는 자동 Return을 보내지 않는다. 전사 실패 시 보관 설정에 따라 임시 음성으로 재시도를 지원한다. 앱 전환, 같은 앱의 다른 입력창, 연속 받아쓰기, 권한 해제에서 엉뚱한 전송이 없어야 한다. |
| **3. 첫 전사 완료** | [초기 설정](../FlashWhisper/Onboarding/OnboardingView.swift#L18)은 [마이크와 손쉬운 사용 권한](../FlashWhisper/Onboarding/PermissionsView.swift#L52)을 요구한다. 단축키 테스트가 끝나도 모델을 설치하지 않은 사용자는 [홈의 안내](../FlashWhisper/Dictation/DictationViews.swift#L112)를 따라 모델을 골라야 한다. | 첫 화면에서 받아쓰기·파일·회의 중 시작할 작업을 선택한다. 파일 사용자는 녹음·입력 권한 없이 진행한다. 언어에 맞는 모델 한 개와 용량을 먼저 보여 준다. 받아쓰기는 실제로 말한 한 문장을 확인하고 끝낸다. 모델 준비 전에는 홈 배너를 ‘모델 설치’로 바꾼다. |

복구는 경쟁 제품 사용자가 직접 요청한 개선점이기도 하다. [Superwhisper 공개 의견](https://feedback.superwhisper.com/feedback/p/shortcut-key-to-paste-last-phrase)에는 받아쓰기 후 글자가 들어가지 않아 기록을 열고 복사한 뒤 원래 앱으로 돌아가야 한다는 사례가 있다. 빈도를 추정할 수 있는 통계는 없다.

### 이어서 검증할 기능

회의록의 첫 시제품은 “민지가 금요일까지 견적서를 보낸다”라는 할 일을 누르면 **12분 34초에 나온 원래 발언**이 재생되는 흐름으로 충분하다. 사용자가 직접 표시한 발언을 모으면 별도 요약 모델 없이도 찾는 시간이 줄었는지 검증할 수 있다.

1. **발언을 바로 확인하는 회의록** — [목록 검색](../FlashWhisper/Home/HomeHistory.swift#L27)의 검색어를 상세 화면으로 전달하고, 다음·이전 결과와 화자별 필터를 추가한다. 회의 중 단축키로 표시한 시점에 ‘결정’이나 ‘할 일’을 붙인다. 회의가 끝나면 시간과 발언자를 포함한 Markdown으로 복사한다. 자동 요약은 이후에 붙이고, 원문 근거가 없는 담당자와 기한은 비워 둔다. 오디오가 만료되면 해당 문장으로 이동한다.
2. **앱별 받아쓰기 설정** — [공유 언어 설정](../FlashWhisper/Settings/DictationSettingsView.swift#L24)과 [Cohere의 원문·정리 모드](../FlashWhisper/Settings/ModelsSettingsView.swift#L274)를 활용한다. 메신저에서는 끝 마침표 생략, 메일에서는 유지, 개발 도구에서는 식별자와 대소문자 보존부터 제공한다. 사용자가 직접 고치면 이번 문서에만 적용할지 사전에 저장할지 선택하게 한다.
3. **재전사 전후 비교** — 현재 [모델 선택](../FlashWhisper/Import/RetranscribeSheet.swift#L94)이 즉시 전역 설정을 바꾼다. [재전사 완료 시](../FlashWhisper/Import/FileImportController.swift#L444)에는 화자 이름과 기존 편집이 교체된다. 모델은 작업별로 고정하고, 취소해도 기존 모델을 유지한다. 새 결과를 채택하기 전까지 이전 편집본을 남긴다.
4. **보관 설정과 내보내기** — [기본 오디오 보관 기간](../FlashWhisper/Application/RecordingCleaner.swift#L49)은 무기한이며, 자동 정리 후에도 본문은 남는다. 받아쓰기에는 ‘기록 안 남김’, 회의에는 ‘전사 후 음성 삭제’를 제공하고 복구·재생 제한을 함께 표시한다. 파일은 [기존 다중 선택](../FlashWhisper/Home/RecordingSelection.swift#L75)에서 Markdown·VTT 일괄 저장을 지원한 뒤 자동 폴더 처리를 검토한다.

출시 전 작은 정리도 필요하다. [도움말](../FlashWhisper/ContentView.swift#L142)은 제목과 아이콘만 표시한다. 모델 설치, 입력 실패 복구, 오디오 보관에 관한 안내를 연결한다. [0.9 변경 내역](../FlashWhisper/WhatsNew/WhatsNewView.swift#L30)에는 회의 녹음과 캘린더 연동을 추가한다.

## 4. 다음 비교 실험

아래는 제안하는 검증 절차다. 실측 전에는 인식률, 처리 속도, 사용자 이탈률에 대한 제품 간 우열을 판단하지 않는다.

| 테스트 | 같은 조건으로 수행할 작업 | 판단 기준 |
| --- | --- | --- |
| 첫 사용 | 각 앱의 새 설정에서 한국어 한 문장 받아쓰기와 기존 파일 1개 전사를 따로 시도한다. | 첫 결과까지 걸린 시간, 권한 요청 수, 설치 후 설정으로 되돌아간 횟수를 기록한다. 모델 다운로드 시간은 분리한다. |
| 받아쓰기 | 동일한 Mac에서 한국어 일반 문장 10개, 한영 혼용 10개, 고유명사·숫자·날짜 10개를 같은 음원으로 반복한다. | 문자 오류율, 고유명사 일치율, 입력 완료까지 걸린 시간의 중앙값과 95백분위, 실패 후 복구 조작 수를 비교한다. 최초 로딩과 재사용, 기본값과 사전 적용, 로컬과 클라우드를 구분한다. |
| 회의 | 결정 3건과 할 일 3건이 있는 30분짜리 3인 모의 회의를 사용한다. 파일 입력과 실시간 입력은 구분한다. | 결정과 할 일을 정확히 찾은 수, 잘못 배정한 담당자 수, 근거 발언을 다시 찾는 시간, 공유용 문서를 완성하는 시간을 잰다. |
| 파일 | 이름이 겹치는 파일을 포함해 10개를 가져오고 1개는 중단 후 재개한다. | 성공한 파일 수, 이름 충돌·덮어쓰기 여부, 교정 전후 본문과 자막의 표기 차이, 일괄 저장에 필요한 조작 수를 확인한다. |
