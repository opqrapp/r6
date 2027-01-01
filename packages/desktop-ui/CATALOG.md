# Desk UI 컴포넌트 목록

[shadcn/ui의 All Components](https://ui.shadcn.com/docs/components) 66종과 Form, Sonner, Confirmation Popover를 포함한다. 첫 열은 사용 설명서, 둘째 열은 Blood 구현으로 연결된다. 원본 링크에서 웹 사용 예를 비교할 수 있다.

소스의 공개 함수는 `deskui` 패키지로 호출한다. 예제의 `theme`, 상태와 메시지는 사용하는 앱에서 공급한다. [갤러리](gallery/main.blood)에서 상태 초기화, 명령 처리, 팝업 레이어를 연결하는 방법을 확인할 수 있다.

## 입력과 선택

| 컴포넌트 | Blood API | shadcn/ui |
| --- | --- | --- |
| [Button](kit/Components/Button/README.md) | [`deskui.button`](kit/Components/Button/button.blood) | [원본](https://ui.shadcn.com/docs/components/base/button) |
| [Button Group](kit/Components/ButtonGroup/README.md) | [`deskui.button_group`](kit/Components/ButtonGroup/button_group.blood) | [원본](https://ui.shadcn.com/docs/components/base/button-group) |
| [Input](kit/Components/Input/README.md) | [`deskui.input`](kit/Components/Input/input.blood) | [원본](https://ui.shadcn.com/docs/components/base/input) |
| [Input Group](kit/Components/InputGroup/README.md) | [`deskui.input_group`](kit/Components/InputGroup/input_group.blood) | [원본](https://ui.shadcn.com/docs/components/base/input-group) |
| [Input OTP](kit/Components/InputOTP/README.md) | [`deskui.input_otp`](kit/Components/InputOTP/input_otp.blood) | [원본](https://ui.shadcn.com/docs/components/base/input-otp) |
| [Textarea](kit/Components/Textarea/README.md) | [`deskui.textarea`](kit/Components/Textarea/textarea.blood) | [원본](https://ui.shadcn.com/docs/components/base/textarea) |
| [Label](kit/Components/Label/README.md) | [`deskui.label`](kit/Components/Label/label.blood) | [원본](https://ui.shadcn.com/docs/components/base/label) |
| [Field](kit/Components/Field/README.md) | [`deskui.field`](kit/Components/Field/field.blood) | [원본](https://ui.shadcn.com/docs/components/base/field) |
| [Checkbox](kit/Components/Checkbox/README.md) | [`deskui.checkbox`](kit/Components/Checkbox/checkbox.blood) | [원본](https://ui.shadcn.com/docs/components/base/checkbox) |
| [Radio Group](kit/Components/RadioGroup/README.md) | [`deskui.radio_group`](kit/Components/RadioGroup/radio_group.blood) | [원본](https://ui.shadcn.com/docs/components/base/radio-group) |
| [Switch](kit/Components/Switch/README.md) | [`deskui.switch`](kit/Components/Switch/switch.blood) | [원본](https://ui.shadcn.com/docs/components/base/switch) |
| [Toggle](kit/Components/Toggle/README.md) | [`deskui.toggle`](kit/Components/Toggle/toggle.blood) | [원본](https://ui.shadcn.com/docs/components/base/toggle) |
| [Toggle Group](kit/Components/ToggleGroup/README.md) | [`deskui.toggle_group`](kit/Components/ToggleGroup/toggle_group.blood) | [원본](https://ui.shadcn.com/docs/components/base/toggle-group) |
| [Select](kit/Components/Select/README.md) | [`deskui.select`](kit/Components/Select/select.blood) | [원본](https://ui.shadcn.com/docs/components/base/select) |
| [Native Select](kit/Components/NativeSelect/README.md) | [`deskui.native_select`](kit/Components/NativeSelect/native_select.blood) | [원본](https://ui.shadcn.com/docs/components/base/native-select) |
| [Combobox](kit/Components/Combobox/README.md) | [`deskui.combobox`](kit/Components/Combobox/combobox.blood) | [원본](https://ui.shadcn.com/docs/components/base/combobox) |
| [Slider](kit/Components/Slider/README.md) | [`deskui.slider`](kit/Components/Slider/slider.blood) | [원본](https://ui.shadcn.com/docs/components/base/slider) |
| [Command](kit/Components/Command/README.md) | [`deskui.command`](kit/Components/Command/command.blood) | [원본](https://ui.shadcn.com/docs/components/base/command) |
| [Form](kit/Components/Form/README.md) | [`deskui.form`](kit/Components/Form/form.blood) | 추가 제공 |
| [Questionnaire](kit/Components/Questionnaire/README.md) | [`deskui.questionnaire`](kit/Components/Questionnaire/questionnaire.blood) | [원본](https://ui.shadcn.com/docs/components/base/questionnaire) |

## 대화상자와 메뉴

| 컴포넌트 | Blood API | shadcn/ui |
| --- | --- | --- |
| [Confirmation Popover](kit/Components/ConfirmationPopover/README.md) | [`deskui.confirmation_popover`](kit/Components/ConfirmationPopover/confirmation_popover.blood) | 추가 제공 |
| [Alert Dialog](kit/Components/AlertDialog/README.md) | [`deskui.alert_dialog`](kit/Components/AlertDialog/alert_dialog.blood) | [원본](https://ui.shadcn.com/docs/components/base/alert-dialog) |
| [Dialog](kit/Components/Dialog/README.md) | [`deskui.dialog`](kit/Components/Dialog/dialog.blood) | [원본](https://ui.shadcn.com/docs/components/base/dialog) |
| [Drawer](kit/Components/Drawer/README.md) | [`deskui.drawer`](kit/Components/Drawer/drawer.blood) | [원본](https://ui.shadcn.com/docs/components/base/drawer) |
| [Sheet](kit/Components/Sheet/README.md) | [`deskui.sheet`](kit/Components/Sheet/sheet.blood) | [원본](https://ui.shadcn.com/docs/components/base/sheet) |
| [Popover](kit/Components/Popover/README.md) | [`deskui.popover`](kit/Components/Popover/popover.blood) | [원본](https://ui.shadcn.com/docs/components/base/popover) |
| [Hover Card](kit/Components/HoverCard/README.md) | [`deskui.hover_card`](kit/Components/HoverCard/hover_card.blood) | [원본](https://ui.shadcn.com/docs/components/base/hover-card) |
| [Tooltip](kit/Components/Tooltip/README.md) | [`deskui.tooltip`](kit/Components/Tooltip/tooltip.blood) | [원본](https://ui.shadcn.com/docs/components/base/tooltip) |
| [Context Menu](kit/Components/ContextMenu/README.md) | [`deskui.context_menu`](kit/Components/ContextMenu/context_menu.blood) | [원본](https://ui.shadcn.com/docs/components/base/context-menu) |
| [Dropdown Menu](kit/Components/DropdownMenu/README.md) | [`deskui.dropdown_menu`](kit/Components/DropdownMenu/dropdown_menu.blood) | [원본](https://ui.shadcn.com/docs/components/base/dropdown-menu) |
| [Menubar](kit/Components/Menubar/README.md) | [`deskui.menubar`](kit/Components/Menubar/menubar.blood) | [원본](https://ui.shadcn.com/docs/components/base/menubar) |
| [Navigation Menu](kit/Components/NavigationMenu/README.md) | [`deskui.navigation_menu`](kit/Components/NavigationMenu/navigation_menu.blood) | [원본](https://ui.shadcn.com/docs/components/base/navigation-menu) |

## 탐색과 배치

| 컴포넌트 | Blood API | shadcn/ui |
| --- | --- | --- |
| [Accordion](kit/Components/Accordion/README.md) | [`deskui.accordion`](kit/Components/Accordion/accordion.blood) | [원본](https://ui.shadcn.com/docs/components/base/accordion) |
| [Collapsible](kit/Components/Collapsible/README.md) | [`deskui.collapsible`](kit/Components/Collapsible/collapsible.blood) | [원본](https://ui.shadcn.com/docs/components/base/collapsible) |
| [Aspect Ratio](kit/Components/AspectRatio/README.md) | [`deskui.aspect_ratio`](kit/Components/AspectRatio/aspect_ratio.blood) | [원본](https://ui.shadcn.com/docs/components/base/aspect-ratio) |
| [Breadcrumb](kit/Components/Breadcrumb/README.md) | [`deskui.breadcrumb`](kit/Components/Breadcrumb/breadcrumb.blood) | [원본](https://ui.shadcn.com/docs/components/base/breadcrumb) |
| [Carousel](kit/Components/Carousel/README.md) | [`deskui.carousel`](kit/Components/Carousel/carousel.blood) | [원본](https://ui.shadcn.com/docs/components/base/carousel) |
| [Direction](kit/Components/Direction/README.md) | [`deskui.direction`](kit/Components/Direction/direction.blood) | [원본](https://ui.shadcn.com/docs/components/base/direction) |
| [Pagination](kit/Components/Pagination/README.md) | [`deskui.pagination`](kit/Components/Pagination/pagination.blood) | [원본](https://ui.shadcn.com/docs/components/base/pagination) |
| [Resizable](kit/Components/Resizable/README.md) | [`deskui.resizable`](kit/Components/Resizable/resizable.blood) | [원본](https://ui.shadcn.com/docs/components/base/resizable) |
| [Scroll Area](kit/Components/ScrollArea/README.md) | [`deskui.scroll_area`](kit/Components/ScrollArea/scroll_area.blood) · [`deskui.scrollbar`](kit/Components/Scrollbar/README.md) | [원본](https://ui.shadcn.com/docs/components/base/scroll-area) |
| [Separator](kit/Components/Separator/README.md) | [`deskui.separator`](kit/Components/Separator/separator.blood) | [원본](https://ui.shadcn.com/docs/components/base/separator) |
| [Sidebar](kit/Components/Sidebar/README.md) | [`deskui.sidebar`](kit/Components/Sidebar/sidebar.blood) | [원본](https://ui.shadcn.com/docs/components/base/sidebar) |
| [Tabs](kit/Components/Tabs/README.md) | [`deskui.tabs`](kit/Components/Tabs/tabs.blood) | [원본](https://ui.shadcn.com/docs/components/base/tabs) |

## 데이터와 날짜

| 컴포넌트 | Blood API | shadcn/ui |
| --- | --- | --- |
| [Calendar](kit/Components/Calendar/README.md) | [`deskui.calendar`](kit/Components/Calendar/calendar.blood) | [원본](https://ui.shadcn.com/docs/components/base/calendar) |
| [Date Picker](kit/Components/DatePicker/README.md) | [`deskui.date_picker`](kit/Components/DatePicker/date_picker.blood) | [원본](https://ui.shadcn.com/docs/components/base/date-picker) |
| [Chart](kit/Components/Chart/README.md) | [`deskui.chart`](kit/Components/Chart/chart.blood) | [원본](https://ui.shadcn.com/docs/components/base/chart) |
| [Table](kit/Components/Table/README.md) | [`deskui.table`](kit/Components/Table/table.blood) | [원본](https://ui.shadcn.com/docs/components/base/table) |
| [Data Table](kit/Components/DataTable/README.md) | [`deskui.data_table`](kit/Components/DataTable/data_table.blood) | [원본](https://ui.shadcn.com/docs/components/base/data-table) |

## 표시와 피드백

| 컴포넌트 | Blood API | shadcn/ui |
| --- | --- | --- |
| [Alert](kit/Components/Alert/README.md) | [`deskui.alert`](kit/Components/Alert/alert.blood) | [원본](https://ui.shadcn.com/docs/components/base/alert) |
| [Avatar](kit/Components/Avatar/README.md) | [`deskui.avatar`](kit/Components/Avatar/avatar.blood) | [원본](https://ui.shadcn.com/docs/components/base/avatar) |
| [Badge](kit/Components/Badge/README.md) | [`deskui.badge`](kit/Components/Badge/badge.blood) | [원본](https://ui.shadcn.com/docs/components/base/badge) |
| [Card](kit/Components/Card/README.md) | [`deskui.card`](kit/Components/Card/card.blood) | [원본](https://ui.shadcn.com/docs/components/base/card) |
| [Empty](kit/Components/Empty/README.md) | [`deskui.empty`](kit/Components/Empty/empty.blood) | [원본](https://ui.shadcn.com/docs/components/base/empty) |
| [Item](kit/Components/Item/README.md) | [`deskui.item`](kit/Components/Item/item.blood) | [원본](https://ui.shadcn.com/docs/components/base/item) |
| [Kbd](kit/Components/Kbd/README.md) | [`deskui.kbd`](kit/Components/Kbd/kbd.blood) | [원본](https://ui.shadcn.com/docs/components/base/kbd) |
| [Progress](kit/Components/Progress/README.md) | [`deskui.progress`](kit/Components/Progress/progress.blood) | [원본](https://ui.shadcn.com/docs/components/base/progress) |
| [Skeleton](kit/Components/Skeleton/README.md) | [`deskui.skeleton`](kit/Components/Skeleton/skeleton.blood) | [원본](https://ui.shadcn.com/docs/components/base/skeleton) |
| [Spinner](kit/Components/Spinner/README.md) | [`deskui.spinner`](kit/Components/Spinner/spinner.blood) | [원본](https://ui.shadcn.com/docs/components/base/spinner) |
| [Toast](kit/Components/Toast/README.md) | [`deskui.toast`](kit/Components/Toast/toast.blood) | [원본](https://ui.shadcn.com/docs/components/base/toast) |
| [Sonner](kit/Components/Sonner/README.md) | [`deskui.sonner`](kit/Components/Sonner/sonner.blood) | 추가 제공 |
| [Typography](kit/Components/Typography/README.md) | [`deskui.typography`](kit/Components/Typography/typography.blood) | [원본](https://ui.shadcn.com/docs/components/base/typography) |

## 대화와 작업 기록

| 컴포넌트 | Blood API | shadcn/ui |
| --- | --- | --- |
| [Attachment](kit/Components/Attachment/README.md) | [`deskui.attachment`](kit/Components/Attachment/attachment.blood) | [원본](https://ui.shadcn.com/docs/components/base/attachment) |
| [Bubble](kit/Components/Bubble/README.md) | [`deskui.bubble`](kit/Components/Bubble/bubble.blood) | [원본](https://ui.shadcn.com/docs/components/base/bubble) |
| [Code Block](kit/Components/CodeBlock/README.md) | [`deskui.code_block`](kit/Components/CodeBlock/code_block.blood) | [원본](https://ui.shadcn.com/docs/components/base/code-block) |
| [Marker](kit/Components/Marker/README.md) | [`deskui.marker`](kit/Components/Marker/marker.blood) | [원본](https://ui.shadcn.com/docs/components/base/marker) |
| [Message](kit/Components/Message/README.md) | [`deskui.message`](kit/Components/Message/message.blood) | [원본](https://ui.shadcn.com/docs/components/base/message) |
| [Message Scroller](kit/Components/MessageScroller/README.md) | [`deskui.message_scroller`](kit/Components/MessageScroller/message_scroller.blood) | [원본](https://ui.shadcn.com/docs/components/base/message-scroller) |
| [Trace](kit/Components/Trace/README.md) | [`deskui.trace`](kit/Components/Trace/trace.blood) | [원본](https://ui.shadcn.com/docs/components/base/trace) |
