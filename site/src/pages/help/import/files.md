---
layout: ../../../layouts/Legal.astro
title: Import tunes from a file
description: Open an Excel, CSV, or text file in Crosstune, or export your song list from Numbers or another app first.
path: /help/import/files
---

# Import tunes from a file

Excel and CSV files both work. Crosstune can open a song list that is an Excel file (`.xlsx`), a CSV or TSV file (`.csv` or `.tsv`), or a text file (`.txt`).

1. [Start an import](/help/import#start-an-import), then choose **Choose File**. On a larger screen, choose **File**.
2. Choose the file with your tunes.
3. If an Excel file has several tabs, choose one, then choose **Continue**. You can import the other tabs after this one.
4. If the file has columns, [check the columns](#check-the-columns).
5. [Check the tunes](/help/import#check-the-tunes) and add them.

Crosstune reads a text file in the same way as [a list that you paste](/help/import/paste). This includes [Markdown](/help/import/paste#lists-with-markdown) and its tables.

## Check the columns

Excel files, CSV files, Google Sheets, and pasted cells have columns. Crosstune shows your columns and where each one goes, such as **Title**, **Key**, or **Learned From**. On a larger screen, this is part of the **Review** page.

Your columns can have any names and be in any order. This file has clear names, so Crosstune knows where each column goes:

```text
Tune,Key,Status,Learned From
Cluck Old Hen,A,Known,Rachel
Forked Deer,D,Learning,Tom
```

- To change where a column goes, choose the name beside it and pick another one. One column must be **Title**.
- To leave a column out, choose **Don't Import**. Crosstune starts with this for a column that it does not recognize.
- If a tuning column shows **Choose**, pick the instrument that the tunings are for.
- If the first row of your list is a tune and not the names of the columns, turn off **First Row Is Column Names**.

For dates in a **Learned On** column, a form such as `2024-05-13` or `May 13, 2024` is always clear. A date such as `5/6/2024` can mean May 6 or June 5, so Crosstune cannot always use it.

## If an Excel file is too large

Any file you import can be up to 10 MB. This limit does not apply to photos.

An Excel file can have up to 1,000,000 cells in all its tabs together, and up to 50,000 characters in one cell. A song list is far below these limits.

If your file is too large, copy the tab with your tunes to a new workbook and import that. You can also save the tab as a CSV file.

## Export from another app

If your list is in an app that saves another kind of file, export it as Excel or CSV first.

### Numbers

On a Mac:

1. Open the spreadsheet in Numbers.
2. Choose **File > Export To > Excel**.
3. If you see a password option, leave it off.
4. Click **Save**, choose a place for the file, then click **Export**.

On an iPhone or iPad:

1. Open the spreadsheet in Numbers.
2. Tap the **Share** button in the toolbar, then tap **Export and Send**.
3. Choose **Excel**.
4. Tap **Save to Files**, then choose a place for the file.

If one sheet in Numbers holds several tables, Numbers can make a separate worksheet for each table when it exports. On an iPhone, this option is **One Per Table**. Each table is then a tab of its own in Crosstune.

### Microsoft Excel

Crosstune cannot open older Excel files that end in `.xls`. To make a copy that it can open:

1. Open the file in Excel.
2. Choose **File > Save As**.
3. Choose **Excel Workbook** as the file type, then save.

Crosstune also cannot open a file that has a password. Remove the password first.

### LibreOffice

1. Open the spreadsheet and go to the sheet with your tunes.
2. Choose **File > Save As**.
3. Choose **Text CSV** as the file type, then save. The file holds only the sheet that is open.

### Google Sheets

You do not need a file. Crosstune can [read your list from Google Sheets](/help/import/google-sheets).

### Documents and PDF files

Copy the list from the document and [paste it](/help/import/paste). If you cannot select the text, take a screenshot and [import it as a photo](/help/import/photos).
