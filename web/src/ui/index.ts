import { Badge } from './Badge'
import { Button } from './Button'
import { Capsule } from './Capsule'
import { IconButton } from './IconButton'
import { Menu } from './Menu'
import { OutsideLink } from './OutsideLink'
import { PageDots } from './PageDots'
import { PressableRow } from './PressableRow'
import { RangeHandles } from './RangeHandles'
import { SearchField } from './SearchField'
import { SegmentedChoice } from './SegmentedChoice'
import { SelectionMark } from './SelectionMark'
import { Slider } from './Slider'
import { Stepper } from './Stepper'
import { Tabs } from './Tabs'
import { ToolPopover } from './ToolPopover'
import { ButtonRow } from './form/ButtonRow'
import { Checkbox } from './form/Checkbox'
import { DateRow } from './form/DateRow'
import { FieldRow } from './form/FieldRow'
import { Group } from './form/Group'
import { Picker } from './form/Picker'
import { SuggestField } from './form/SuggestField'
import { Switch } from './form/Switch'
import { TextField } from './form/TextField'

/** Every control in the library. The library page shows each under a heading of its name. */
export const CONTROLS = [
  Button,
  IconButton,
  Tabs,
  PageDots,
  PressableRow,
  OutsideLink,
  SegmentedChoice,
  Capsule,
  Badge,
  Switch,
  Checkbox,
  SelectionMark,
  Stepper,
  Slider,
  RangeHandles,
  ToolPopover,
  ButtonRow,
  Group,
  FieldRow,
  TextField,
  Picker,
  DateRow,
  SuggestField,
  SearchField,
  Menu,
] as const

/**
 * Every other PascalCase export of `src/ui/*.tsx` and `src/ui/form/*.tsx`, with why the library
 * page has no section for it. The page test fails on an export in neither list.
 */
export const NOT_LIBRARY_CONTROLS: Readonly<Record<string, string>> = {
  ActionButtonRow: 'a row of an app screen, built from Button',
  ConfirmProvider: 'provider; the confirmation shows in the Menu section',
  ControlDescription: 'internal helper that describes a control',
  LeaveReport: 'internal helper that reports an overlay has left',
  FeatureIcon: 'drawn icon tile that leads a row, not a control',
  FileInput: 'hidden file picker that a Button opens',
  EmptyState: 'screen filler, not a control',
  EmptyStateSlot: 'exit wrapper for an empty state, not a control',
  PlaceholderRows: 'drawn rows of an empty state, shown in the Motion section',
  TipCard: 'one-time tip in the content, shown in the Motion section',
  FiltersBarButton: 'app list chrome',
  ErrorLine: 'inline message, not a control',
  Mark: 'brand mark',
  FilterRow: 'app list chrome',
  KeyGrid: 'app content: a grid of musical keys',
  KeyPill: 'app content: a musical key',
  KeyTileFace: 'app content: a musical key',
  KeyTileButton: 'app content: an item by its musical key and title',
  RenamableTitle: 'page title that renames in place, part of a page header',
  NotesField: "an item page's notes, a TextField that saves as it is typed",
  ListHeader: 'app list chrome',
  MapMessage: 'part of the location map',
  LocationMap: 'app content: a map',
  Grabber: 'a mark that Sheet and PanelHandle draw, not a control',
  PanelHandle: "part of an app panel, shown on the recordings map's open place",
  PopoverDialog: 'overlay container used by other controls',
  ToolPanelPopover: 'the popover of ToolPopover, shown through ToolPopover',
  PageSection: 'page layout, not a control',
  GrowingList: 'motion wrapper that opens and closes its children, not a control',
  PlayingLevelBars: 'a mark the playing list row draws, not a control',
  PressableList: 'the list form of PressableRow, shown in its section',
  PressableOption: 'a row of PressableList, shown in its section',
  PointerOverlay: 'overlay container used by other controls',
  FullScreenCover: 'full-window container whose demo would need app content, such as lyrics',
  ZoomOrigin: 'marks the control a FullScreenCover zooms out of, not a control',
  MenuAtPoint: 'variant of Menu opened at a point, shown through Menu',
  ActionSheet: 'the touch form of Menu, shown through Menu',
  RangeEdge: 'internal part of RangeHandles',
  RowList: 'list rows are outside the control library',
  RowListNote: 'list rows are outside the control library',
  RowListHeading: 'list rows are outside the control library',
  PickerSheet: 'the shell of the app pickers, a Sheet holding a SearchField and a RowList',
  SheetPinned: 'layout area inside a Sheet that stays above its scrolling content',
  Row: 'list rows are outside the control library',
  RowSwipe: 'list row gesture, outside the control library',
  SwipeGroup: 'list row gesture, outside the control library',
  StatusGlyph: 'list rows are outside the control library',
  PickGlyph: 'drawn glyph of a picker row',
  ChosenMark: "drawn glyph of a single-choice list's chosen row",
  CapsuleLabel: 'drawn capsule with no control in it, shown through Capsule',
  ActionSlot: 'list row slot, outside the control library',
  SlotButton: 'list row slot, outside the control library',
  Ring: 'drawn circle around a row slot glyph',
  TransportMark: 'drawn glyph of a row slot',
  TransportGlyph: 'drawn glyph of a row slot',
  NowPlayingGlyph: 'drawn glyph of a row slot',
  DownloadGlyph: 'drawn glyph of a row slot',
  LinkOutGlyph: 'drawn glyph of a row slot',
  DownloadingGlyph: 'drawn glyph of a row slot',
  RecordingControlGlyph: 'drawn glyph of a row slot',
  LinkControlGlyph: 'drawn glyph of a row slot',
  StatusSplitBar: 'app content: a status chart',
  Sheet: 'overlay container, shown in the Sheets and toasts section',
  Tip: 'tooltip helper, not a control',
  TipTrigger: 'tooltip helper, not a control',
  TraceRing: 'drawn feedback ring, not a control',
  AttentionRing: 'drawn ring around another control, not a control',
  WorkingMark: 'spinner drawn inside Button',
  WorkingStatus: 'status text of a working Button',
  DateCalendar: 'the calendar DateRow opens, shown through DateRow',
  MonthGrid: "the month view of a recording's date editor, beside DateCalendar",
  YearGrid: "the year view of a recording's date editor, beside DateCalendar",
  DateGridHeader: 'the heading and page arrows of DateCalendar, MonthGrid, and YearGrid',
  DateGridFooter:
    'the Now row of DateCalendar, MonthGrid, and YearGrid, with an optional Clear Date',
  StatusSegmentedControl: 'app form field built from SegmentedChoice',
  ToastProvider: 'provider; the toast shows in the Sheets and toasts section',
  ShownScope: 'provider that marks hidden content, draws nothing',
}
