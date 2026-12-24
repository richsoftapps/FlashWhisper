# FlashWhisper 회귀 검사

macOS에서 저장소 루트를 기준으로 실행한다. Xcode의 Debug 빌드에 포함된 모듈과 동적 라이브러리를 사용한다.

```sh
derived="$(mktemp -d)"
xcodebuild -project FlashWhisper.xcodeproj -scheme FlashWhisper \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO build
Tests/run-checks.sh "$derived"
```

기존 빌드를 사용한다면 첫 번째 인수로 해당 DerivedData 폴더를 지정한다. 패키지 캐시를 따로 둔 빌드는 두 번째 인수로 SourcePackages 폴더를 지정한다. 오디오 유형 판별에 macOS의 Launch Services를 사용한다.

테스트 실행기는 임시 홈 디렉터리에서 시작한다. 임시 경로인지 확인한 후 SwiftData 마이그레이션, 교정, 검색, 회의록, 보관 정책을 검사한다. 폴더 감시 검사는 2초짜리 무음 WAV 파일 10개를 추가하고 첫 전사를 일시 정지했다가 재개한다. 음성 인식은 테스트 모델로 대체한다. 실제 파일 읽기, 작업 대기열, 저장, Markdown·WebVTT 내보내기를 거쳐 결과물 20개를 확인한다.

## 실제 Mac에서 확인할 동작

테스트 계정과 예제 녹음으로 확인한다. 음성 자동 삭제를 켜면 새 회의 녹음은 처리 후 복구할 수 없다.

| 확인할 기능 | 조작과 기대 결과 |
| --- | --- |
| 첫 파일 전사 | 첫 실행에서 Transcribe audio or video를 선택한다. 모델을 준비한 뒤 마이크나 손쉬운 사용 권한을 요청하지 않고 파일 선택기가 열린다. |
| 받아쓰기 체험 | Dictate in any app을 선택하고 한국어 모델을 준비한다. 단축키를 누르고 말한 문장이 화면에 표시된다. 체험 문장은 Home과 다른 앱에 남지 않는다. |
| 받아쓰기 실패 | 전사가 실패하면 다른 앱 위에 "Could not transcribe"가 뜬다. Try Again을 누르면 지금 커서가 있는 곳에 입력된다. 모델이 없을 때는 Choose Model이 창을 닫아 둔 상태에서도 Models 설정을 연다. Recording window가 None이어도 안내는 보인다. |
| 앱 전환 | 전사 중에 다른 앱으로 옮긴다. 기록을 보관하면 Paste Here가, No history이면 클립보드에 복사했다는 안내가 뜬다. |
| 화면 이동 | Home을 내려 기록을 열고 Meetings에 다녀오면 그 기록이 그대로 열려 있다. 사이드바의 Home을 다시 누르면 목록이 있던 위치로 돌아온다. 기록을 연 채 파일을 끌어다 놓으면 진행 상황이 보이는 목록 맨 위로 간다. 예전 회의를 연 채 메뉴 막대에서 Record Meeting을 고르면 새 회의 화면이 열린다. |
| 녹음 시작 버튼 | Home 위쪽의 녹음 아이콘에 포인터를 두면 이름과 단축키가 뜬다. 누르면 녹음 창이 뜨고 아이콘 자리에 시간이 가는 빨간 정지 버튼이 나온다. 정지하면 전사 진행 상황이 Home에 보인다. 기록이 없을 때는 빈 화면의 Start Recording도 같다. |
| 회의 자동 녹음 | When a call starts를 자동으로 두고 통화를 시작한다. "Recording this meeting"이 뜨고, Don't Record를 누르면 녹음이 버려지고 그 통화는 다시 녹음되지 않는다. |
| 언어 불일치 | Language를 Korean으로 두고 영어 전용 모델로 바꾼다. 사이드바의 Korean이 주황색 경고로 바뀌고, 메뉴 맨 위에서 한국어를 아는 모델로 바꾸거나 모델 설정을 열 수 있다. 메뉴 막대의 Language에도 같은 항목이 있다. |
| 온보딩 건너뛰기 | 권한 단계에서 권한 없이 Set Up Later를 누르면 메인 창이 열리고 빠진 권한이 위에 표시된다. 모델을 내려받는 중에 건너뛰어도 고른 언어가 유지되고 내려받기가 이어진다. |
| 화자 되돌리기 | 전사 줄 위에 포인터를 두고 숫자키로 화자를 바꾼다. 위쪽에 "Moved one passage to …"가 뜨고 Undo와 ⌘Z가 화자와 이름을 되돌린다. 화자 합치기와 Merge with Previous도 같다. 찾기 창에 숫자를 입력할 때는 화자가 바뀌지 않는다. |
| 앱별 문체 | Settings → Dictation → App preferences에서 두 앱에 Message와 Email을 지정한다. 같은 평서문을 번갈아 입력해 끝 마침표가 달라지는지 확인한다. Code 모드에서는 커서 앞 문장에 따라 식별자 대소문자를 바꾸지 않는다. |
| 회의록 | 녹음 화면에서 ⌘B로 표시하고 메뉴에서 Decision 또는 Action item을 추가한다. 녹음 후 Notes의 항목을 누르면 원래 구간으로 이동하고 보관한 음성이 재생된다. |
| 검색 | Home에서 검색한 기록을 열면 검색어가 이어진다. ⌘F로 검색하고 화자를 필터링한 뒤 ⌘G와 ⇧⌘G로 일치하는 구간을 이동한다. |
| 기록 보관 | Settings → Application → Storage에서 No history를 선택한다. 새 받아쓰기는 대상 앱에만 입력되고 기존 기록은 유지된다. 회의 음성 자동 삭제를 켠 뒤 만든 회의는 처리가 끝나면 원문과 북마크만으로 구간을 확인할 수 있다. |
| 여러 기록 내보내기 | Home 또는 Meetings에서 여러 기록을 선택하고 내보내기 버튼을 누른다. 저장된 수와 건너뛴 수를 확인한다. 시간이 없는 기록은 자막 내보내기에서 제외한다. |
| 폴더 감시 | Settings → Application → Watch folder에서 테스트 폴더를 고르고 Markdown and WebVTT를 선택한다. 기존 파일과 하위 폴더는 건너뛴다. 새 파일은 앱이 실행 중일 때 5초 간격으로 두 번 같은 크기와 수정 시각이 확인되면 처리된다. |
