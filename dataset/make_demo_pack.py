"""Synthetic files for demonstrating Docuveil. Every person and number is made up.

    dataset/.venv/Scripts/python dataset/make_demo_pack.py

Writes demo/ at the repo root. Each file shows one feature (see demo/README.md).
"""

import random
from pathlib import Path

from fpdf import FPDF

from scan_ocr import draw, scan

OUT = Path(__file__).resolve().parent.parent / 'demo'
NOTE = 'SYNTHETIC SAMPLE - NOT A REAL DOCUMENT'


def pdf(path, lines):
    p = FPDF()
    p.add_page()
    p.set_font('Helvetica', size=13)
    for line in lines + ['', NOTE]:
        p.cell(0, 9, line, new_x='LMARGIN', new_y='NEXT')
    p.output(str(path))


def photo(path, lines, seed):
    img = scan(random.Random(seed), draw('\n'.join(lines + [NOTE]), 'arial.ttf', 30))
    img.save(path, quality=80)


marksheet = [
    'SYNTHETIC UNIVERSITY OF PUNE', 'Statement of Marks',
    'Name of the Student : Asha Rajesh Verma', 'Seat No. : S482913', 'Semester : II',
    'Date of Birth : 04/07/2001', 'CGPA : 8.74', 'Result : PASS',
]
aadhaar = [
    'GOVERNMENT OF INDIA', 'Asha R. Verma', 'DOB : 04/07/2001', 'FEMALE',
    '2345 6789 0123', 'D/O : Rajesh Verma, 12 Sample Nagar, Pune',
]
pan = [
    'INCOME TAX DEPARTMENT', 'GOVT. OF INDIA', 'Permanent Account Number Card', 'ABCPV1234F',
    'Name', 'ASHA RAJESH VERMA', "Father's Name", 'RAJESH VERMA', 'Date of Birth', '04/07/2001',
]
certificate = [
    'FICTIONAL INSTITUTE OF TECHNOLOGY', 'DEGREE CERTIFICATE', 'This is to certify that',
    'Asha Rajesh Varma', 'has been awarded the degree of', 'B.Sc. Computer Science', 'in the year 2023',
]
insurance = [
    'Sample General Insurance', 'Policy Schedule', 'Policy No. : POL48291355',
    'Policyholder Name : Asha Rajesh Verma', 'Sum Insured : Rs. 5,00,000',
    'Policy Expiry Date : 20/12/2026', 'Nominee : Rajesh Verma',
]

OUT.mkdir(exist_ok=True)
pdf(OUT / '1_marksheet_original.pdf', marksheet)
pdf(OUT / '2_marksheet_edited.pdf', [l.replace('8.74', '9.40') for l in marksheet])
photo(OUT / '3_marksheet_rescan.jpg', marksheet, 5)
pdf(OUT / '4_aadhaar.pdf', aadhaar)
pdf(OUT / '5_pan.pdf', pan)
pdf(OUT / '6_marksheet_wrong_dob.pdf', [l.replace('04/07/2001', '14/07/2001') for l in marksheet])
pdf(OUT / '7_certificate_spelling.pdf', certificate)
pdf(OUT / '8_insurance_expiring.pdf', insurance)
macro = OUT / '9_offer_letter_with_macro.docm'
macro.write_bytes(b'PK\x03\x04' + b'\x00' * 26 + b'word/vbaProject.bin' + b'\x00' * 64)
print('wrote', len(list(OUT.iterdir())), 'files to', OUT)
