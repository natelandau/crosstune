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
  /** For an installed package's own text: the only version the text was checked for. */
  version?: string
}

/** Code that reaches the browser but that a build's list of modules does not show. */
export interface HandKeptLicense {
  name: string
  /** Why the entry is needed. */
  reason: string
  /** The installed package that holds this code or depends on it. */
  partOf?: string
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

function handKeptEntry(entry: HandKeptLicense, root: string): LicenseEntry {
  const { name, partOf, committed, endsBefore } = entry
  const holder = findInstalled(partOf ?? name, root)
  const heading = partOf
    ? `${name} (part of ${holder.name} ${holder.version})`
    : `${name} ${holder.version}`
  if (committed) {
    if (committed.version && committed.version !== holder.version) {
      throw new Error(
        `${name} ${holder.version} is installed, but ${committed.file} was checked for ` +
          `${committed.version}: compare it with the text of the installed version at ` +
          `${committed.source}, then change the version of its hand-kept license entry`,
      )
    }
    return { name, heading, license: committed.license, texts: [committedText(name, committed)] }
  }
  const installed = partOf ? findInstalled(name, holder.folder) : holder
  const texts = packageTexts(installed)
  return {
    name,
    heading,
    license: installed.license,
    texts: endsBefore ? texts.map((text) => textBefore(name, text, endsBefore)) : texts,
  }
}

/** The packages in node_modules that the modules come from. */
function bundledPackages(
  moduleIds: Iterable<string>,
  handKept: readonly HandKeptLicense[],
): InstalledPackage[] {
  const packages = new Map<string, InstalledPackage>()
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
    packages.set(`${found.name} ${found.version}`, found)
  }
  return [...packages.values()]
}

const sameWords = (text: string) => text.replace(/\s+/g, ' ').trim()

/** Build the license file. Throw when a package or a license text it needs is missing. */
export function licenseText({ title, root, moduleIds, handKept }: LicenseTextOptions): string {
  const entries = new Map<string, LicenseEntry>()
  for (const entry of handKept.map((kept) => handKeptEntry(kept, root))) {
    entries.set(entry.heading, entry)
  }
  for (const found of bundledPackages(moduleIds, handKept)) {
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
