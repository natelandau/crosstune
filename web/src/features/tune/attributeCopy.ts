export const ADD_VALUE = 'Add'
/** An attribute's accessible name: its label, then its value or the prompt to add one. */
export const attributeRowName = (label: string, text: string | null = null) =>
  `${label}, ${text ?? ADD_VALUE}`
export const DETAILS_SECTION = 'Details'
/** The last row of Details, which opens the menu of the fields still empty. */
export const ADD_DETAIL = 'Add Detail…'
export const LISTS_GROUP = 'Lists'
/** The accessible name of the buttons under a tune's title. */
export const PROPERTY_BUTTONS_LABEL = 'Status, type, time signature, genre, and tunings'
/** The first item of a field's menu, and a capo picker's empty choice, which clear the value. */
export const NONE_CHOICE = 'None'
/** The tuning menu's item that opens the tuning editor, for a tuning not in the list. */
export const OTHER_TUNING = 'Other Tuning…'
/** The type menu's item that opens the type editor, for a type not in the list. */
export const OTHER_TYPE = 'Other Type…'
/** The genre menu's item that opens the genre editor, for a genre not in the list. */
export const OTHER_GENRE = 'Other Genre…'
/** The parts menu's item that opens the parts editor, for parts not in the list. */
export const OTHER_PARTS = 'Other Parts…'
/** The tuning menu's submenu of capo frets. */
export const CAPO_MENU = 'Capo'
