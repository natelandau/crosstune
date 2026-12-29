// Builds the text of /licenses.txt: the license of every open source package whose code a build
// sends to the browser. The web app and the site both use it, and the site installs its own
// packages only, so this file imports nothing but Node's modules.
import { existsSync, readdirSync, readFileSync, realpathSync } from 'node:fs'
import { basename, dirname, isAbsolute, join } from 'node:path'

export const LICENSE_FILE = 'licenses.txt'

/** A license text kept in the repository, for code whose installed package has none. */
export interface CommittedText {
  file: string
  /** The license's SPDX identifier. */
  license: string
  /** The address the text was copied from. */
  source: string
}

/** The version an entry was checked for, so that an update of the package fails the build. */
export interface CheckedVersion {
  version: string
  /** What to compare after an update, as an instruction. */
  compare: string
}

/** Code that reaches the browser but that a build's list of modules does not show. */
export interface HandKeptLicense {
  name: string
  /** Why the entry is needed. */
  reason: string
  /**
   * The package that holds this code. The license file leaves the entry out when the build holds
   * no code of that package.
   */
  partOf?: string
  /** The version of code inside another package, when it is known and no source map gives it. */
  version?: string
  /** The checked version of the package, or of the package that this code is part of. */
  checked?: CheckedVersion
  /** Used in place of the installed package's own text. */
  committed?: CommittedText
  /** Drop the package's text from this line on. */
  endsBefore?: string
  /** The start of the module IDs of helper code that this package adds to a build. */
  modulePrefix?: string
}

export interface LicenseTextOptions {
  title: string
  /** The folder whose node_modules folder holds the hand-kept packages. */
  root: string
  /** Every module in the built files. */
  moduleIds: Iterable<string>
  handKept: readonly HandKeptLicense[]
}

interface InstalledPackage {
  name: string
  version: string
  license: string
  folder: string
}

interface BundledPackage extends InstalledPackage {
  /** The packages inside its own files, by name, each with its version when that is known. */
  inner: Map<string, string | undefined>
}

interface LicenseEntry {
  name: string
  heading: string
  license: string
  texts: string[]
}

const LICENSE_FILE_NAME = /^(licen[cs]e|copying)(-[\w-]+)?(\.(md|txt))?$/i
const NOTICE_FILE_NAME = /^notice(\.(md|txt))?$/i

/** Read the package in a folder, or null when the folder holds no package of its own. */
function readPackage(folder: string): InstalledPackage | null {
  const file = join(folder, 'package.json')
  if (!existsSync(file)) return null
  const { name, version, license } = JSON.parse(readFileSync(file, 'utf8')) as {
    name?: string
    version?: string
    license?: unknown
  }
  // A package may hold a package.json without a name, which only sets the module format.
  if (!name || !version) return null
  if (typeof license !== 'string') {
    throw new Error(
      `${name} ${version}: expected a license name in ${file}, got ${JSON.stringify(license)}`,
    )
  }
  return { name, version, license, folder }
}

function parentFolders(folder: string): string[] {
  const parent = dirname(folder)
  return parent === folder ? [folder] : [folder, ...parentFolders(parent)]
}

function packageOfModule(file: string): InstalledPackage {
  for (const folder of parentFolders(dirname(file))) {
    if (basename(folder) === 'node_modules') break
    const found = readPackage(folder)
    if (found) return found
  }
  throw new Error(`${file}: expected a package.json with a name and a version above this file`)
}

function findInstalled(name: string, from: string): InstalledPackage {
  for (const folder of parentFolders(from)) {
    const candidate = join(folder, 'node_modules', name)
    // pnpm links each package to a folder that has the package's own dependencies beside it.
    const found = existsSync(candidate) ? readPackage(realpathSync(candidate)) : null
    if (found) return found
  }
  throw new Error(
    `${name} is not installed: expected node_modules/${name}/package.json in ${from} or above it. ` +
      'Remove its hand-kept license entry if the build no longer uses it.',
  )
}

const readText = (file: string) =>
  readFileSync(file, 'utf8')
    .replace(/\r\n/g, '\n')
    .replace(/^(\s*\n)+/, '')
    .trimEnd()

/** The package's license files, then its NOTICE file, which the Apache License says to pass on. */
function packageTexts({ name, version, folder }: InstalledPackage): string[] {
  const files = readdirSync(folder).sort()
  const read = (pattern: RegExp) =>
    files
      .filter((file) => pattern.test(file))
      .map((file) => readText(join(folder, file)))
      .filter(Boolean)
  const licenses = read(LICENSE_FILE_NAME)
  if (licenses.length === 0) {
    throw new Error(
      `${name} ${version} has no license text: expected a LICENSE file in ${folder}. ` +
        'Add a hand-kept license entry with a committed text.',
    )
  }
  return [...licenses, ...read(NOTICE_FILE_NAME)]
}

function committedText(name: string, { file }: CommittedText): string {
  const text = existsSync(file) ? readText(file) : ''
  if (!text) throw new Error(`${name} has no license text: expected it in ${file}`)
  return text
}

function textBefore(name: string, text: string, line: string): string {
  const end = text.indexOf(line)
  if (end < 0) throw new Error(`${name}: expected the line "${line}" in its license text`)
  return text.slice(0, end).trimEnd()
}

/** Build the entry for code of `holder`: the package itself, or a part of it when partOf is set. */
function handKeptEntry(
  { name, partOf, version, checked, committed, endsBefore, modulePrefix }: HandKeptLicense,
  holder: InstalledPackage,
  innerVersion?: string,
): LicenseEntry {
  if (checked && checked.version !== holder.version) {
    throw new Error(
      `${holder.name} ${holder.version} is installed, but the hand-kept license entry for ${name} ` +
        `was checked for ${checked.version}: ${checked.compare}, then change its checked version`,
    )
  }
  const installed = committed ? null : partOf ? findInstalled(name, holder.folder) : holder
  // An installed copy may be newer than the one inside the holder's file, so its version says
  // nothing about that code. A package that adds helper code to the build adds its own.
  const partVersion = innerVersion ?? version ?? (modulePrefix ? installed?.version : undefined)
  const heading = partOf
    ? `${partVersion ? `${name} ${partVersion}` : name} (part of ${holder.name} ${holder.version})`
    : `${name} ${holder.version}`
  if (committed) {
    return { name, heading, license: committed.license, texts: [committedText(name, committed)] }
  }
  const source = installed ?? holder
  const texts = packageTexts(source)
  return {
    name,
    heading,
    license: source.license,
    texts: endsBefore ? texts.map((text) => textBefore(name, text, endsBefore)) : texts,
  }
}

/** Build an entry's part of the file: nothing when the build holds no code that it covers. */
function handKeptEntries(
  entry: HandKeptLicense,
  root: string,
  moduleIds: readonly string[],
  bundled: readonly BundledPackage[],
): LicenseEntry[] {
  const { name, partOf, modulePrefix } = entry
  if (modulePrefix && !moduleIds.some((id) => id.startsWith(modulePrefix))) return []
  if (!partOf || modulePrefix) return [handKeptEntry(entry, findInstalled(partOf ?? name, root))]
  return bundled
    .filter((holder) => holder.name === partOf)
    .map((holder) => handKeptEntry(entry, holder, holder.inner.get(name)))
}

/** Read the packages that a file's source map names, each with the version its folder names. */
function packagesInSourceMap(file: string): Map<string, string | undefined> {
  const packages = new Map<string, string | undefined>()
  if (!existsSync(`${file}.map`)) return packages
  const { sources } = JSON.parse(readFileSync(`${file}.map`, 'utf8')) as {
    sources: (string | null)[]
  }
  for (const source of sources) {
    const [, folders, name] =
      /^(.*(?:^|\/))node_modules\/((?:@[^/]+\/)?[^/]+)\//.exec(source ?? '') ?? []
    if (folders === undefined || !name) continue
    // pnpm keeps a package in `name@version` or `name/version`, with `+` for the slash of a scope.
    const version = [name, name.replace('/', '+')]
      .map((stored) => folders.split(stored).at(-1) ?? '')
      .map((rest) => /^[@/](\d+\.\d+\.\d+[^/_(]*)/.exec(rest)?.[1])
      .find(Boolean)
    packages.set(name, version)
  }
  return packages
}

/** Throw when a package's source maps name a package that no entry covers. */
function requireInnerEntries(
  bundled: readonly BundledPackage[],
  handKept: readonly HandKeptLicense[],
) {
  for (const holder of bundled) {
    for (const [name, version] of holder.inner) {
      if (handKept.some((entry) => entry.partOf === holder.name && entry.name === name)) continue
      throw new Error(
        `${holder.name} ${holder.version} holds the code of ${version ? `${name} ${version}` : name}, ` +
          `as its source map shows: expected a hand-kept license entry with that name and ` +
          `partOf '${holder.name}'`,
      )
    }
  }
}

/** The packages in node_modules that the modules come from. */
function bundledPackages(
  moduleIds: readonly string[],
  handKept: readonly HandKeptLicense[],
): BundledPackage[] {
  const packages = new Map<string, BundledPackage>()
  for (const id of moduleIds) {
    if (handKept.some(({ modulePrefix }) => modulePrefix && id.startsWith(modulePrefix))) continue
    const file = id.replace(/^\0/, '').replace(/\?.*$/, '')
    if (!isAbsolute(file) || !existsSync(file)) {
      throw new Error(
        `${JSON.stringify(id)} is in the build but is not a file: expected a hand-kept license ` +
          'entry whose modulePrefix names the package that adds it',
      )
    }
    if (!file.includes('/node_modules/')) continue
    const found = packageOfModule(file)
    const key = `${found.name} ${found.version}`
    const bundled = packages.get(key) ?? { ...found, inner: new Map() }
    packages.set(key, bundled)
    for (const [name, version] of packagesInSourceMap(file)) {
      if (name !== found.name) bundled.inner.set(name, version)
    }
  }
  return [...packages.values()]
}

const sameWords = (text: string) => text.replace(/\s+/g, ' ').trim()

/** Build the license file. Throw when a package or a license text it needs is missing. */
export function licenseText({ title, root, moduleIds, handKept }: LicenseTextOptions): string {
  const ids = [...moduleIds]
  const bundled = bundledPackages(ids, handKept)
  requireInnerEntries(bundled, handKept)
  const entries = new Map<string, LicenseEntry>()
  for (const entry of handKept.flatMap((kept) => handKeptEntries(kept, root, ids, bundled))) {
    entries.set(entry.heading, entry)
  }
  for (const found of bundled) {
    const heading = `${found.name} ${found.version}`
    if (entries.has(heading)) continue
    entries.set(heading, {
      name: found.name,
      heading,
      license: found.license,
      texts: packageTexts(found),
    })
  }

  const firstWith = new Map<string, string>()
  const sections = [...entries.values()]
    .sort((a, b) => a.name.localeCompare(b.name, 'en') || a.heading.localeCompare(b.heading, 'en'))
    .map(({ heading, license, texts }) => {
      const written = texts.map((text) => {
        const words = sameWords(text)
        const earlier = firstWith.get(words)
        if (earlier) return `The license text is the same as for ${earlier}, above.`
        firstWith.set(words, heading)
        return text
      })
      return [`${'='.repeat(80)}\n${heading}\nLicense: ${license}`, ...written].join('\n\n')
    })
  return `${[title, ...sections].join('\n\n')}\n`
}

/**
 * A Vite plugin that adds the ID of every module in the built files to `moduleIds`. Each build
 * needs its own: the app, its workers, and its service worker.
 */
export function recordModules(moduleIds: Set<string>) {
  return {
    name: 'record-modules',
    apply: 'build' as const,
    generateBundle(
      _options: unknown,
      bundle: Record<string, { type: string; moduleIds?: string[] }>,
    ) {
      for (const file of Object.values(bundle)) {
        for (const id of file.moduleIds ?? []) moduleIds.add(id)
      }
    },
  }
}
