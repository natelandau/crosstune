import { PROVIDER_LABELS } from '../../../constants'
import { MUSIC_SERVICES, MUSIC_SERVICES_HELP, SEARCHABLE_PROVIDERS } from '../searchProviders'
import { SETTINGS_GROUPS } from '../settingsPaths'
import { useMusicServicesSetting } from '../useMusicServicesSetting'
import { Group } from '../../../ui/form/Group'
import { Switch } from '../../../ui/form/Switch'
import { PendingGroup } from '../PendingGroup'

/** The services a tune's recording search covers. */
export function MusicServicesGroups() {
  const { providers, toggle, error } = useMusicServicesSetting()
  if (!providers) return <PendingGroup />
  return (
    <Group
      id={SETTINGS_GROUPS.musicServices}
      header={MUSIC_SERVICES}
      help={MUSIC_SERVICES_HELP}
      error={error ?? undefined}
    >
      {SEARCHABLE_PROVIDERS.map((provider) => (
        <Switch
          key={provider}
          label={PROVIDER_LABELS[provider]}
          isSelected={providers.has(provider)}
          onChange={(on) => toggle(provider, on)}
        />
      ))}
    </Group>
  )
}
