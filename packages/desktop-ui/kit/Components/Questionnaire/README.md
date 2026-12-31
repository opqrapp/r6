# Questionnaire

여러 단계를 오가며 선택하거나 직접 답변을 입력합니다.

```blood
deskui.questionnaire(mut v, "survey", survey,
    theme, answer)
```

`survey.apply(move event)`가 반환한 ID로 `cmds.focus(id)`를 호출합니다. 질문별로 `mode`, `allow_text`, `optional`을 지정합니다. 선택 질문도 명시적으로 건너뛰어야 진행됩니다. `complete`가 참이면 각 질문의 `picks`, `text`, `skipped`를 읽습니다.
