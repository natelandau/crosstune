// The pricing section: plan prices, bullets, and the chart that compares the plans.
export const PRICING_TITLE = 'Free for every tune you play. Premium when you want more'
export const PRICING_LEDE =
  "Every account holds up to 5 recordings for free. Premium adds unlimited recordings and 3 GB of storage. You don't need a card for a free account."

export const PRICES = { monthly: '$4.99', yearly: '$49.99', yearlySaving: '17%' }

/** The billing periods the plan card switches between, yearly first. */
export const BILLING = {
  yearly: {
    label: 'Yearly',
    price: PRICES.yearly,
    per: 'a year',
    saving: `Save ${PRICES.yearlySaving}`,
  },
  monthly: { label: 'Monthly', price: PRICES.monthly, per: 'a month', saving: '' },
} as const

export const PLAN_FREE = {
  name: 'Free',
  tagline: 'Manage the lists of songs you know.',
  price: '$0',
  per: 'forever',
  bullets: [
    'Unlimited songs and lists, with lyrics, tunings, and filters',
    'Links to every music service, playing inside the app',
    'Import your existing tunes and recordings',
    'Up to 5 recordings',
    'Offline use, sync to all your devices, and export',
    '100 MB of synced storage for recordings and scans',
  ],
}

export const PLAN_PREMIUM = {
  name: 'Crosstune Premium',
  tagline: 'Keep every recording with its song.',
  bullets: [
    'Everything in Free',
    'Unlimited recordings, within storage',
    'Import handwritten or printed song lists from photos',
    '3 GB of storage, about 800 three-minute recordings',
  ],
}

/** A chart value the page draws as a check mark. */
export const YES = 'Yes'

export const PLAN_CHART = {
  name: 'Compare Free and Premium',
  plans: { free: 'Free', premium: 'Premium' },
  groups: [
    {
      name: 'Your songs',
      rows: [
        { feature: 'Songs, lists, lyrics, and links', free: 'Unlimited', premium: 'Unlimited' },
        { feature: 'Up to 20 scans per tune', free: YES, premium: YES },
        { feature: 'Tuner, stats, import, and export', free: YES, premium: YES },
        {
          feature: 'Import song lists from photos',
          free: 'Up to 3 photos in total',
          premium: 'Up to 100 photos a month',
        },
      ],
    },
    {
      name: 'Recordings',
      rows: [
        { feature: 'Recordings', free: 'Up to 5', premium: 'Unlimited, within storage' },
        { feature: 'Speed, pitch, loops, and Isolate', free: YES, premium: YES },
        { feature: 'Trim', free: YES, premium: YES },
      ],
    },
    {
      name: 'Your devices',
      rows: [
        { feature: 'Offline use', free: YES, premium: YES },
        { feature: 'Sync to all your devices', free: YES, premium: YES },
        { feature: 'Synced storage', free: '100 MB', premium: '3 GB' },
      ],
    },
  ],
}
