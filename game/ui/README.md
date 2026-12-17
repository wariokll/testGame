# Экран диспетчера

Автономно, из корня: `godot --path game res://ui/dispatch.tscn`.
Демонстрационный стенд включает только два переключателя, пять станций и
объявленный обрыв ввода. Это не симулятор от Core и не длительность игры.

Для карты загрузите PackedScene, до добавления в дерево вызовите
`ui.configure(spec, preload("res://core/grid_sim.gd"), presentation)`.
При наличии `res://core/mission_eval.gd` карта оценивается общим
`evaluate(spec, trail)`; если его нет, интерфейс не выдумывает результат.
Параметр presentation необязателен: `labels` (ID → локализованное имя),
`positions` (ID узла → [x,y] от 0 до 1), `title`, `eyebrow`, `brief`,
`commands` (разрешённые варианты вместо автоматически собранных),
`evaluate` (Callable(trail) → {status,reason} только при необходимости).
Сохраняются только подтверждённые состояния. Начальный turn=0 не входит в
trail. Внешний владелец подписывается на
`turn_committed(snapshot, commands, events)` и `mission_finished(status, reason)`.

Проверьте через `godot --headless --path game --script res://ui/dispatch_smoke.gd`.
Тест через кнопки проходит ожидание, отключение, обрыв и обход и проверяет,
что редактирование сбрасывает предпросмотр, повторное подтверждение невозможно,
прогноз не тратит ход, показаны причина поражения и победа. Читаемость и
удобство для реального игрока этим автоматическим тестом не измеряются.

В объединённом checkout также запускается
`godot --headless --path game --script res://ui/dispatch_contract_smoke.gd`.
Этот тест загружает реальные шесть JSON-карт и матрицу QA из
`tests/fixtures/scenario_replays.json`: проводит каждый из 12 планов через
пульт и кнопки, проверяет предпросмотр, число событий и исход экрана. Он
не дублирует расчёты снабжения из независимого теста сценариев.

Проверка компоновки из объединённого checkout:
`godot --headless --path game --script res://ui/dispatch_layout_smoke.gd`.
Каждый контракт открывается из каталога при 800×600 и 960×720.
Тест проверяет, что видны вся схема и действия, панель подтверждения
остаётся при прокрутке, а внесение действия устраняет предупреждение о
пропуске точного окна, не меняя правила оценки контракта.

## Сохранённая цепочка «Депо»

Главная сцена предлагает четыре последовательных учебных контракта и
отдельный каталог шести диагностических карт. Диагностика не читает и
не меняет контрольную точку. В «Депо» следующий контракт (или финал)
открывается после победы и успешной записи. Поражение сохраняется;
«Повторить с начала» сбрасывает только текущий контракт. При сбое
записи следующий ход и переходы блокируются, пока не нажата
«Повторить запись» и файл не записан. Черновики после закрытия не
восстанавливаются. Повреждённые или несовместимые записи не заменяются.

`godot --headless --path game --script res://ui/depot_campaign_ui_smoke.gd`
проходит четыре контракта через кнопки, создаёт и открывает сцены снова,
вводит контролируемый сбой записи хода и перехода, проверяет сохранённый
финал и отсутствие изменений исходного битого файла. Тест использует
отдельный синтетический слот; для CI запускайте с изолированным XDG.


### Continuation: «Дежурная бригада»

The original Depot ending now unlocks a separate three-contract dispatch.
The bridge and catalog reread the existing Depot checkpoint and replay its four
wins before opening the continuation; no shortcut or migrated slot is used.
The chapter owns `user://contour_depot_relief.json`; returning to Depot,
starting the next chapter and opening either ending never reset the other.
If its data or either required save is damaged, the UI explains the problem and
leaves both files intact. After a successful turn the usual checkpoint/retry
rules apply. Source-only test: `tests/relief_flow.gd`; `tools/test.sh` also
exercises restart and resume in two actual Godot processes.


### Campaign chapter catalog

The depot ends in «Дежурная бригада», then «Каналы» opens as a new chapter
with the first contract «Каналы · Живая перемычка». Either the previous
ending or the appropriate catalog card can open a chapter. The launcher
uses the ordered descriptors in `slice_launcher.gd`; adding a chapter
means adding its own descriptor and manifest, never editing an installed
chapter's JSON or reusing its slot. Before entry, the launcher replays each
prerequisite ending from its current on-disk checkpoint. Looking at the
catalog does not start a game or even read a locked chapter's content.
`tools/test.sh` covers the full eight-contract path, compact layout, and
two-process resumes in each continuation.
