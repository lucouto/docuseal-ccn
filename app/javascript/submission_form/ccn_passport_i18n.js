// CCN fork — 004 passport verification: texts of the passport step (specs/004-passport-verification, T015).
// Kept out of upstream's i18n.js so a rebase never conflicts on it.
const texts = {
  en: {
    title: 'Your passport',
    guidance: 'Photograph the whole identity page of your passport (the page with your photo): flat, sharp, no glare, with the two lines of characters at the bottom visible.',
    take_photo: 'Take a photo',
    choose_file: 'Choose a photo or PDF',
    use_phone: 'On a computer? Scan this code to continue on your phone, or upload a photo or scan of the identity page.',
    reading: 'Reading your passport…',
    verified: 'Passport verified. You can now sign.',
    staff_validated: 'Passport already checked by our team.',
    corrected: 'Your form now matches your passport. You can now sign.',
    corrections_intro: 'Some details on your form differ from your passport. Accept the passport values to continue:',
    form_value: 'Form',
    passport_value: 'Passport',
    accept: 'Accept the corrections',
    refuse: 'Refuse',
    confirm_refuse: 'Without the corrections the form cannot be signed and our team will contact you. Refuse anyway?',
    retake: 'We could not read your passport. Take a new photo of the whole identity page, flat and without glare.',
    try_later: 'Please try again later.',
    unavailable: 'Passport verification is temporarily unavailable. Please try again in a few minutes.',
    team_informed: 'Our team has been informed and will contact you.',
    renew: 'Your passport must be valid until at least {date}. Please renew it.',
    too_young: 'Participants must be born on or before 31/12/2008.',
    other_person: 'This passport does not seem to match the person registered.',
    refused: 'You did not accept the corrections, so the form cannot be signed yet.',
    attempts_exhausted: 'Too many attempts.',
    nationality: 'Nationality read on the passport',
    match: 'matches',
    unreadable_field: 'not readable',
    max_size: 'Photo or PDF, up to 15 MB.',
    error: 'Something went wrong. Please try again.'
  },
  fr: {
    title: 'Votre passeport',
    guidance: 'Photographiez toute la page d\'identité de votre passeport (la page avec votre photo) : à plat, nette, sans reflet, avec les deux lignes de caractères du bas bien visibles.',
    take_photo: 'Prendre une photo',
    choose_file: 'Choisir une photo ou un PDF',
    use_phone: 'Sur un ordinateur ? Scannez ce code pour continuer sur votre téléphone, ou envoyez une photo ou un scan de la page d\'identité.',
    reading: 'Lecture de votre passeport…',
    verified: 'Passeport vérifié. Vous pouvez maintenant signer.',
    staff_validated: 'Passeport déjà vérifié par notre équipe.',
    corrected: 'Votre bulletin correspond maintenant à votre passeport. Vous pouvez signer.',
    corrections_intro: 'Certaines informations de votre bulletin diffèrent de votre passeport. Acceptez les valeurs du passeport pour continuer :',
    form_value: 'Bulletin',
    passport_value: 'Passeport',
    accept: 'Accepter les corrections',
    refuse: 'Refuser',
    confirm_refuse: 'Sans les corrections, le bulletin ne peut pas être signé et notre équipe vous contactera. Refuser quand même ?',
    retake: 'Nous n\'avons pas pu lire votre passeport. Reprenez une photo de toute la page d\'identité, à plat et sans reflet.',
    try_later: 'Merci de réessayer plus tard.',
    unavailable: 'La vérification du passeport est momentanément indisponible. Réessayez dans quelques minutes.',
    team_informed: 'Notre équipe est prévenue et vous contactera.',
    renew: 'Votre passeport doit être valable au moins jusqu\'au {date}. Merci de le renouveler.',
    too_young: 'Les participants doivent être nés au plus tard le 31/12/2008.',
    other_person: 'Ce passeport ne semble pas correspondre à la personne inscrite.',
    refused: 'Vous n\'avez pas accepté les corrections : le bulletin ne peut pas encore être signé.',
    attempts_exhausted: 'Trop de tentatives.',
    nationality: 'Nationalité lue sur le passeport',
    match: 'conforme',
    unreadable_field: 'illisible',
    max_size: 'Photo ou PDF, jusqu\'à 15 Mo.',
    error: 'Une erreur est survenue. Merci de réessayer.'
  }
}

export default function passportText (locale, key, params = {}) {
  const lang = String(locale || 'en').toLowerCase().startsWith('fr') ? 'fr' : 'en'
  const value = texts[lang][key] || texts.en[key] || key

  return value.replace(/\{(\w+)\}/g, (_, name) => params[name] ?? '')
}
