// FORK CHANGE (new file): the French words of what Danon adds, see danon.dart. The wording
// follows app_fr.arb ("vous", "titre", "playlist", "plugin").

/// Texts of the interface.
const frenchUi = <String, String>{
  // ───── settings and menus ─────
  'Audio quality': 'Qualité audio',
  'Backup': 'Sauvegarde',
  "What's New": 'Nouveautés',
  'Settings': 'Paramètres',
  'Plugins': 'Plugins',
  'MCP': 'MCP',
  'Search online for missing lyrics': 'Chercher en ligne les paroles manquantes',
  'Asks lrclib.net for synced lyrics of local tracks that have none. It sends the artist, title, album and length of the track, nothing else. What is found stays on this computer.':
      "Demande à lrclib.net les paroles synchronisées des titres locaux qui n'en ont pas. Seuls l'artiste, le titre, l'album et la durée sont envoyés. Ce qui est trouvé reste sur cet ordinateur.",
  'Original project (GPL-3.0)': "Projet d'origine (GPL-3.0)",
  'Not while this plugin may run local programs: its new versions wait for your confirmation.':
      'Pas tant que ce plugin peut exécuter des programmes locaux : ses nouvelles versions attendent votre accord.',
  'This link is not secure ({0}). Use one that starts with https://':
      "Ce lien n'est pas sécurisé ({0}). Utilisez-en un qui commence par https://",
  'Liked Songs': 'Titres aimés',
  'This playlist no longer exists.': "Cette playlist n'existe plus.",
  'Not in the library': 'Absent de la bibliothèque',
  'Missing': 'Introuvable',
  'Cancel': 'Annuler',
  'Try again': 'Réessayer',

  // ───── power saving mode (lib/power_saving.dart) ─────
  'Power saving': "Économie d'énergie",
  'Power saving mode': 'Mode économie',
  'Uses as little as possible: no automatic update check and no online lyrics, the playing indicator stands still, memory goes back to Windows sooner, and the quality analysis waits. Music plays as usual.':
      "Utilise le moins possible : pas de vérification automatique des mises à jour ni de paroles en ligne, indicateur de lecture figé, mémoire rendue plus vite à Windows, analyse de qualité en attente. La musique joue comme d'habitude.",
  'Power saving mode is on. Turn it off in Settings > General to {0}.':
      'Le mode économie est activé. Désactivez-le dans Paramètres → Général pour {0}.',
  'search for lyrics online': 'chercher les paroles en ligne',
  'check for updates': 'vérifier les mises à jour',
  'update Danon': 'mettre à jour Danon',
  'analyse the audio quality': 'analyser la qualité audio',
  'Paused while power saving mode is on.': 'En pause tant que le mode économie est activé.',
  'Paused while power saving mode is on: nothing is asked online, lyrics already found are still shown.':
      'En pause tant que le mode économie est activé : rien n\'est demandé en ligne, les paroles déjà trouvées restent affichées.',
  'Paused while power saving mode is on: new tracks are analysed once it is off.':
      'En pause tant que le mode économie est activé : les nouveaux titres seront analysés quand il sera désactivé.',
  'Automatic checks are paused while power saving mode is on.':
      'Les vérifications automatiques sont en pause tant que le mode économie est activé.',

  // ───── audio quality ─────
  'Analyze the library in the background': 'Analyser la bibliothèque en arrière-plan',
  'Reads each local track once to measure its real quality: spectrum, lowpass cutoff, bit depth, dynamics. Nothing leaves your computer.':
      'Lit chaque titre local une fois pour mesurer sa vraie qualité : spectre, coupure des aigus, profondeur, dynamique. Rien ne quitte votre ordinateur.',
  'Analyze everything again': 'Tout réanalyser',
  'Retry {0} failed': 'Réessayer les échecs ({0})',
  'Your library': 'Votre bibliothèque',
  'Add a music folder and its tracks will show up here.':
      "Ajoutez un dossier musical et ses titres s'afficheront ici.",
  'All': 'Tous',
  'Authentic': 'Authentiques',
  'Lossy': 'Avec perte',
  'Fake or re-encoded': 'Faux ou réencodés',
  'Inconclusive': 'Incertains',
  'Failed': 'Échec',
  'Waiting': 'En attente',
  'Nothing in this category.': 'Rien dans cette catégorie.',
  'Analyzing: {0} of {1} tracks done': 'Analyse : {0} titres sur {1}',
  'cut at {0}': 'coupé à {0}',
  'This track is waiting to be analysed.': "Ce titre attend d'être analysé.",
  'This track has not been analysed.': "Ce titre n'a pas été analysé.",
  'Analyze now': 'Analyser maintenant',
  'This track could not be analysed.': "Ce titre n'a pas pu être analysé.",
  'Unknown error': 'Erreur inconnue',
  'Score {0}/100': 'Note {0}/100',
  'Confidence {0}%': 'Confiance {0} %',
  'Spectrogram not available. Analyze again to rebuild it.':
      "Spectrogramme indisponible. Relancez l'analyse pour le recréer.",
  'Spectrogram not available': 'Spectrogramme indisponible',
  'Loading the spectrogram…': 'Chargement du spectrogramme…',
  'Spectrogram': 'Spectrogramme',
  'Average spectrum': 'Spectre moyen',
  'Format': 'Format',
  'Sample rate': 'Échantillonnage',
  'Channels': 'Canaux',
  '{0} (fake stereo)': '{0} (fausse stéréo)',
  'Bit depth': 'Profondeur (bits)',
  '{0} used of {1}': '{0} utiles sur {1}',
  '{0} (float)': '{0} (flottant)',
  'Bitrate': 'Débit',
  'Duration': 'Durée',
  'Bandwidth': 'Bande passante',
  'Lowpass cutoff': 'Coupure des aigus',
  'none found': 'aucune',
  'Peak': 'Crête',
  'Average level (RMS)': 'Niveau moyen (RMS)',
  'Dynamic range': 'Plage dynamique',
  'Crest factor': 'Facteur de crête',
  'Clipping': 'Saturation',
  'none': 'aucune',
  '{0} passages': '{0} passages',
  'Encoder': 'Encodeur',
  'Analysed': 'Analysé le',
  'Analyze again': "Relancer l'analyse",

  // names of the verdicts (lib/quality/verdict.dart)
  'Inconclusive analysis': 'Analyse non concluante',
  'Unsure': 'Incertain',
  'Fake lossless': 'Faux lossless',
  'Suspect lossless': 'Lossless suspect',
  'Fake Hi-Res': 'Faux Hi-Res',
  'Fake 24-bit': 'Faux 24 bits',
  'Fake 32-bit': 'Faux 32 bits',
  'Authentic Hi-Res': 'Hi-Res authentique',
  'Hi-Res': 'Hi-Res',
  'Authentic lossless': 'Lossless authentique',
  'Lossless': 'Lossless',
  'Re-encoded': 'Réencodé',

  // ───── backup ─────
  'Back up your library': 'Sauvegarder votre bibliothèque',
  'Include my music files': 'Inclure mes fichiers de musique',
  'Copies your music folders into the backup, with lyrics and covers.':
      'Copie vos dossiers musicaux dans la sauvegarde, avec les paroles et les pochettes.',
  'Copies your music folders into the backup, with lyrics and covers: {0} track, about {1}. Off, the backup is small: settings, analyses, likes and playlists.':
      'Copie vos dossiers musicaux dans la sauvegarde, avec les paroles et les pochettes : {0} titre, environ {1}. Désactivé, la sauvegarde est petite : paramètres, analyses, titres aimés et playlists.',
  'Copies your music folders into the backup, with lyrics and covers: {0} tracks, about {1}. Off, the backup is small: settings, analyses, likes and playlists.':
      'Copie vos dossiers musicaux dans la sauvegarde, avec les paroles et les pochettes : {0} titres, environ {1}. Désactivé, la sauvegarde est petite : paramètres, analyses, titres aimés et playlists.',
  'Include plugins and their data': 'Inclure les plugins et leurs données',
  'Plugins can store sign-in details. Keep the file private if you turn this on.':
      "Les plugins peuvent contenir des identifiants de connexion. Ne partagez pas le fichier si vous activez cette option.",
  'Create backup…': 'Créer une sauvegarde…',
  'Your settings are copied as they are, including an MCP token if you set one.':
      'Vos paramètres sont copiés tels quels, y compris le token MCP si vous en avez un.',
  'Danon backup': 'Sauvegarde Danon',
  'Save backup': 'Enregistrer la sauvegarde',
  'Making the backup': 'Création de la sauvegarde',
  'Backup saved ({0}): {1}': 'Sauvegarde enregistrée ({0}) : {1}',
  '{0} music file included.': '{0} fichier de musique inclus.',
  '{0} music files included.': '{0} fichiers de musique inclus.',
  'Not found, so left out: {0}.': 'Introuvable, donc non inclus : {0}.',
  'Cancelled.': 'Annulé.',
  'Something went wrong: {0}': 'Une erreur est survenue : {0}',
  '{0} of {1} · {2}': '{0} sur {1} · {2}',

  // steps of a backup or restore (lib/backup)
  'Reading your data': 'Lecture de vos données',
  'Listing your music': 'Inventaire de votre musique',
  'Saving your data': 'Enregistrement de vos données',
  'Copying music': 'Copie de la musique',
  'Finishing': 'Finalisation',
  'Reading the backup': 'Lecture de la sauvegarde',
  'Restoring music': 'Restauration de la musique',
  'Restoring your data': 'Restauration de vos données',
  'Done': 'Terminé',

  // ───── restore ─────
  'Restore': 'Restaurer',
  'Restore from backup…': 'Restaurer une sauvegarde…',
  'The backup is read completely before anything is replaced.':
      'La sauvegarde est lue en entier avant de remplacer quoi que ce soit.',
  'Open backup': 'Ouvrir la sauvegarde',
  'settings': 'paramètres',
  '{0} analysis': '{0} analyse',
  '{0} analyses': '{0} analyses',
  'search history': 'historique de recherche',
  'likes and playlists': 'titres aimés et playlists',
  'plugins': 'plugins',
  'plugin data': 'données des plugins',
  'music ({0} file, {1})': 'musique ({0} fichier, {1})',
  'music ({0} files, {1})': 'musique ({0} fichiers, {1})',
  'Restore this backup?': 'Restaurer cette sauvegarde ?',
  'Made on {0}.': 'Créée le {0}.',
  'Made on {0} with Danon {1}.': 'Créée le {0} avec Danon {1}.',
  'It contains: {0}.': 'Elle contient : {0}.',
  'The restore is finished the next time Danon starts. What it contains then replaces what you have now, which is kept in a "before-restore" folder in case you want it back.':
      'La restauration se termine au prochain démarrage de Danon. Son contenu remplace alors vos données actuelles, qui sont gardées dans un dossier « before-restore » au cas où vous voudriez les récupérer.',
  'Continue': 'Continuer',
  'Restore its plugins too?': 'Restaurer aussi ses plugins ?',
  'Plugins are programs made by other people, and they run as soon as Danon starts. Say yes only if this backup is yours, or if you trust whoever made it.':
      "Les plugins sont des programmes faits par d'autres personnes, et ils se lancent dès que Danon démarre. N'acceptez que si cette sauvegarde est à vous, ou si vous faites confiance à la personne qui l'a créée.",
  'They replace the plugins you have now. The right to start programs and to update by themselves stays off until you turn it on again in Settings → Plugins.':
      "Ils remplacent vos plugins actuels. Le droit de lancer des programmes et de se mettre à jour tout seuls reste désactivé jusqu'à ce que vous le réactiviez dans Paramètres → Plugins.",
  'Restore plugins': 'Restaurer les plugins',
  'Leave them out': 'Ne pas les restaurer',
  'asks to start {0}': 'demande à lancer {0}',
  'any program': "n'importe quel programme",
  'connects to {0}': 'se connecte à {0}',
  'any site': "n'importe quel site",
  'no network, no programs': 'aucun réseau, aucun programme',
  '{0} and {1} more': '{0} et {1} de plus',
  '• and {0} more': '• et {0} de plus',
  'Put the music here': 'Mettre la musique ici',
  'Restoring': 'Restauration',
  'Ready.': "C'est prêt.",
  '{0} music file put in place.': '{0} fichier de musique mis en place.',
  '{0} music files put in place.': '{0} fichiers de musique mis en place.',
  '{0} music file put in place ({1} already there).':
      '{0} fichier de musique mis en place ({1} déjà présent).',
  '{0} music files put in place ({1} already there).':
      '{0} fichiers de musique mis en place ({1} déjà présents).',
  'Quit Danon and open it again to finish.': 'Quittez Danon et rouvrez-le pour terminer.',
  'A restore is waiting for Danon to restart': 'Une restauration attend le redémarrage de Danon',
  'From {0}, prepared {1}. It is applied when Danon starts again: use Quit Danon here (closing the window can leave it running in the tray).':
      "Depuis {0}, préparée le {1}. Elle s'applique au redémarrage de Danon : utilisez « Quitter Danon » ici (fermer la fenêtre peut le laisser tourner près de l'horloge).",
  'Cancel it': "L'annuler",
  'Quit Danon': 'Quitter Danon',
  'The waiting restore was cancelled. Nothing was changed.':
      "La restauration en attente a été annulée. Rien n'a changé.",
  'Last restore: {0}, applied.': 'Dernière restauration : {0}, appliquée.',
  'Your previous data is in {0}.': 'Vos données précédentes sont dans {0}.',
  'Last restore: {0}, not applied. {1}': 'Dernière restauration : {0}, non appliquée. {1}',
  'Data replaced by earlier restores is kept: {0}.':
      'Les données remplacées par les restaurations précédentes sont gardées : {0}.',
  'Delete it': 'Les supprimer',
  'Delete the kept data?': 'Supprimer les données gardées ?',
  'This deletes the data that earlier restores replaced ({0}). It cannot be recovered.':
      'Les données remplacées par les restaurations précédentes ({0}) seront supprimées. Elles ne pourront pas être récupérées.',
  'Delete': 'Supprimer',
  'Deleted {0} folder of old data.': "{0} dossier d'anciennes données supprimé.",
  'Deleted {0} folders of old data.': "{0} dossiers d'anciennes données supprimés.",

  // ───── moved or missing files ─────
  'Moved or missing files': 'Fichiers déplacés ou manquants',
  'Checking…': 'Vérification…',
  'Not checked yet': 'Pas encore vérifié',
  'Every file Danon remembers is where it was':
      'Tous les fichiers connus de Danon sont à leur place',
  '{0} track can no longer be found': '{0} titre est introuvable',
  '{0} tracks can no longer be found': '{0} titres sont introuvables',
  'Check again': 'Revérifier',
  'After moving your music to another drive or computer, point Danon at its new place: files are recognised by name and size, and their analyses, likes and places in playlists follow them.':
      "Si vous avez déplacé votre musique sur un autre disque ou ordinateur, montrez son nouvel emplacement à Danon : les fichiers sont reconnus à leur nom et à leur taille, et leurs analyses, « J'aime » et places dans les playlists les suivent.",
  'Music folders not found: {0}. Remove them from your music folders (Settings → Plugins → Local music) once you have relinked.':
      'Dossiers musicaux introuvables : {0}. Retirez-les de vos dossiers musicaux (Paramètres → Plugins → Musique locale) une fois vos fichiers retrouvés.',
  'Find them in a folder…': 'Les chercher dans un dossier…',
  'Forget them': 'Les oublier',
  'Look here': 'Chercher ici',
  'Looking for your files': 'Recherche de vos fichiers',
  'No file of that folder matches a missing track ({0} audio file looked at). A file is recognised by its name and size.':
      'Aucun fichier de ce dossier ne correspond à un titre manquant ({0} fichier audio examiné). Un fichier est reconnu à son nom et à sa taille.',
  'No file of that folder matches a missing track ({0} audio files looked at). A file is recognised by its name and size.':
      'Aucun fichier de ce dossier ne correspond à un titre manquant ({0} fichiers audio examinés). Un fichier est reconnu à son nom et à sa taille.',
  '{0} track found again; analyses, likes and playlists follow.':
      "{0} titre retrouvé ; analyses, « J'aime » et playlists suivent.",
  '{0} tracks found again; analyses, likes and playlists follow.':
      "{0} titres retrouvés ; analyses, « J'aime » et playlists suivent.",
  'The folder was added to your music.': 'Le dossier a été ajouté à votre musique.',
  '{0} file skipped: several files fit and Danon does not guess.':
      '{0} fichier ignoré : plusieurs fichiers correspondent et Danon ne devine pas.',
  '{0} files skipped: several files fit and Danon does not guess.':
      '{0} fichiers ignorés : plusieurs fichiers correspondent et Danon ne devine pas.',
  'Forget {0} missing track?': 'Oublier {0} titre manquant ?',
  'Forget {0} missing tracks?': 'Oublier {0} titres manquants ?',
  'Their analyses are deleted, and they leave your liked songs and playlists. If the files come back later, they are analysed again.':
      'Leurs analyses sont supprimées, et ils quittent vos titres aimés et vos playlists. Si les fichiers reviennent plus tard, ils seront réanalysés.',
  'Forget': 'Oublier',
  'Forgot {0} missing track.': '{0} titre manquant oublié.',
  'Forgot {0} missing tracks.': '{0} titres manquants oubliés.',

  // ───── what's new and updates ─────
  'Update {0}': 'Mise à jour {0}',
  'Loading…': 'Chargement…',
  'The release notes could not be read.': "Les notes de version n'ont pas pu être lues.",
  'Danon {0} · based on YesPlayMusic (GPL-3.0)': 'Danon {0} · basé sur YesPlayMusic (GPL-3.0)',
  'Updates': 'Mises à jour',
  'Danon {0} is available': 'Danon {0} est disponible',
  'You have {0}.': 'Vous avez la version {0}.',
  'Published {0}.': 'La nouvelle date du {0}.',
  'Danon looks for a newer version once a day. Nothing is downloaded until you ask for it.':
      "Danon cherche une nouvelle version une fois par jour. Rien n'est téléchargé sans votre accord.",
  'Automatic checks are off (Settings → About).':
      'La vérification automatique est désactivée (Paramètres → À propos).',
  'Release page': 'Page de la version',
  'Update now': 'Mettre à jour',
  'Update now downloads Danon {0} from GitHub ({1}), checks it against its published SHA-256, replaces the program files and restarts Danon. Your library, settings and analyses stay where they are.':
      '« Mettre à jour » télécharge Danon {0} depuis GitHub ({1}), vérifie son empreinte SHA-256 publiée, remplace les fichiers du programme et redémarre Danon. Votre bibliothèque, vos paramètres et vos analyses ne bougent pas.',
  'This release cannot be installed from inside the app.':
      "Cette version ne peut pas s'installer depuis l'application.",
  'To update: download the new version, close Danon, and unzip it over the old one (or anywhere). Your library, settings and analyses stay where they are.':
      "Pour mettre à jour : téléchargez la nouvelle version, fermez Danon et décompressez-la par-dessus l'ancienne (ou ailleurs). Votre bibliothèque, vos paramètres et vos analyses ne bougent pas.",
  'Downloading: {0} of {1}': 'Téléchargement : {0} sur {1}',
  'Checking and installing…': 'Vérification et installation…',
  'Restarting Danon…': 'Redémarrage de Danon…',
  'The update failed.': 'La mise à jour a échoué.',
  'Danon was updated to {0}': 'Danon a été mis à jour vers {0}',
  'Version {0}': 'Version {0}',
  'Installed': 'Installée',
  'Action required: {0}': 'À faire : {0}',
  'Action required': 'À faire',
  'New': 'Nouveau',
  'Changed': 'Modifié',
  'Fixed': 'Corrigé',
  'Jump to': 'Aller à',
};

/// Sentences other parts of the code make in English: verdicts, errors.
const frenchMessages = <String, String>{
  // ───── why a track got its verdict (lib/quality/verdict.dart) ─────
  'The track is too short or too quiet to draw a reliable conclusion.':
      'Le titre est trop court ou trop silencieux pour conclure.',
  'Spectrum cut sharply at {0}: the signature of an MP3/AAC of about {1} kb/s converted to {2}.':
      "Spectre coupé net à {0} : la signature d'un MP3/AAC d'environ {1} kb/s converti en {2}.",
  'Spectrum cut sharply at {0}. Either an MP3 of about {1} kb/s that was converted, or a master filtered at 20 kHz.':
      "Spectre coupé net à {0}. Soit un MP3 d'environ {1} kb/s qui a été converti, soit un master filtré à 20 kHz.",
  'Abrupt cutoff at {0} ({1} {2} dB drop). Only much weaker content remains above it, up to {3}.':
      "Coupure brutale à {0} (chute de {2} dB). Au-dessus, il ne reste qu'un signal beaucoup plus faible, jusqu'à {3}.",
  'A lossless master normally fades out gradually: a wall like this comes from a lowpass filter.':
      "Un master lossless s'atténue normalement peu à peu : un mur pareil vient d'un filtre qui coupe les aigus.",
  'Abrupt cutoff at {0} ({1} {2} dB drop), then no signal at all up to {3}.':
      "Coupure brutale à {0} (chute de {2} dB), puis plus aucun signal jusqu'à {3}.",
  'A truly lossless file keeps signal up to the limit of its sample rate.':
      "Un vrai fichier lossless garde du signal jusqu'à la limite de son échantillonnage.",
  'Likely source: an MP3 or AAC of about {0} kb/s.':
      "Source probable : un MP3 ou AAC d'environ {0} kb/s.",
  'Most of the time the spectrum stops at {0}; only short bursts go higher. Probably a lossy source hidden by those bursts.':
      "La plupart du temps, le spectre s'arrête à {0} ; seuls de brefs pics montent plus haut. C'est probablement une source avec perte, cachée par ces pics.",
  'Between the bursts, the spectrum drops {0} dB at {1} and stays there.':
      'Entre les pics, le spectre chute de {0} dB à {1} et ne remonte pas.',
  'What reaches higher comes in brief bursts, such as the harmonics of clipping (a very loud master) or added effects.':
      "Ce qui monte plus haut arrive par brefs pics, comme les harmoniques de la saturation (un master très fort) ou des effets ajoutés.",
  'Sampled at {0} but with no measurable signal above {1}: 44.1 or 48 kHz audio that was upscaled.':
      "Échantillonné à {0}, mais sans signal mesurable au-dessus de {1} : de l'audio en 44,1 ou 48 kHz qui a été gonflé.",
  'No content beyond {0}, although {1} would allow up to {2}.':
      "Rien au-delà de {0}, alors que {1} permettrait d'aller jusqu'à {2}.",
  'The real gain is that of a CD-quality file: the file is just bigger.':
      "En réalité, c'est la qualité d'un CD : le fichier est juste plus gros.",
  'Declared as {0}-bit, but only {1} bits carry information.':
      "Annoncé en {0} bits, mais seuls {1} bits portent de l'information.",
  'The {0} least significant bits are zero on every sample measured.':
      'Les {0} bits de poids faible sont à zéro sur tous les échantillons mesurés.',
  'Likely source: a {0}-bit file simply repackaged as {1}-bit.':
      'Source probable : un fichier {0} bits simplement remballé en {1} bits.',
  'Real signal measured up to {0} and {1} bits actually in use.':
      "Vrai signal mesuré jusqu'à {0} et {1} bits réellement utilisés.",
  'Real signal measured up to {0}.': "Vrai signal mesuré jusqu'à {0}.",
  'Continuous spectrum up to {0}, no trace of lossy encoding.':
      "Spectre continu jusqu'à {0}, aucune trace d'encodage avec perte.",
  'Content measured up to {0}, well beyond the 22 kHz of a CD.':
      "Contenu mesuré jusqu'à {0}, bien au-delà des 22 kHz d'un CD.",
  'The spectrum shows no abrupt cutoff below {0}.':
      'Le spectre ne montre aucune coupure brutale sous {0}.',
  '{0} bits actually used out of {1} declared.': '{0} bits réellement utilisés sur {1} annoncés.',
  'Effective depth: {0} bits out of {1}.': 'Profondeur réelle : {0} bits sur {1}.',
  '{0} kb/s declared, but the bandwidth ({1}) matches a {2} of about {3} kb/s.':
      "{0} kb/s annoncés, mais la bande passante ({1}) correspond à un {2} d'environ {3} kb/s.",
  'The file was compressed at a low bitrate then inflated again: the displayed bitrate does not reflect the real quality.':
      'Le fichier a été compressé à bas débit puis regonflé : le débit affiché ne reflète pas la vraie qualité.',
  'Measured bandwidth: {0} (expected for {1} kb/s: close to 20 kHz).':
      'Bande passante mesurée : {0} (attendue pour {1} kb/s : proche de 20 kHz).',
  'Lossy file ({0}), {1} kb/s. No abnormal cutoff in the spectrum.':
      'Fichier avec perte ({0}), {1} kb/s. Aucune coupure anormale dans le spectre.',
  'Lossy file ({0}), {1} kb/s. Measured bandwidth: {2}, consistent with this bitrate.':
      'Fichier avec perte ({0}), {1} kb/s. Bande passante mesurée : {2}, cohérente avec ce débit.',
  'Lossy format: part of the information in the master is permanently missing.':
      "Format avec perte : une partie de l'information du master est perdue pour de bon.",
  'At this bitrate, the difference from a lossless file is hard to hear.':
      "À ce débit, la différence avec un fichier lossless s'entend à peine.",
  'Fine for everyday listening.': "Très bien pour l'écoute de tous les jours.",
  'Low bitrate: artifacts may be audible on high frequencies and transients.':
      "Débit faible : des défauts peuvent s'entendre dans les aigus et les attaques.",
  'Low-pass filter announced by the encoder: {0}.':
      "Coupure des aigus annoncée par l'encodeur : {0}.",
  'Low-pass filter announced by the encoder: {0} ({1}).':
      "Coupure des aigus annoncée par l'encodeur : {0} ({1}).",
  'Fake stereo: both channels are identical (duplicated mono).':
      'Fausse stéréo : les deux canaux sont identiques (du mono dupliqué).',
  'Heavy clipping: {0} saturated passages detected (very compressed or too loud master).':
      'Forte saturation : {0} passages saturés détectés (master très compressé ou trop fort).',
  'This looks like a slowed-down version. Slowing a track down also moves its highest frequencies down, so this cut alone does not prove a lossy source.':
      "On dirait une version ralentie. Ralentir un titre fait aussi descendre ses fréquences les plus hautes : cette coupure seule ne prouve donc pas une source avec perte.",

  // ───── why a track could not be analysed (lib/quality) ─────
  'File not found or not readable ({0}).': 'Fichier introuvable ou illisible ({0}).',
  'Track too long or too high-resolution to analyze.':
      'Titre trop long ou de trop haute résolution pour être analysé.',
  'Track too long or too high-resolution to analyze (not enough memory).':
      'Titre trop long ou de trop haute résolution pour être analysé (pas assez de mémoire).',
  'No audio could be decoded.': "Aucun son n'a pu être décodé.",
  'Decoded audio ({0} s) does not match the file ({1} s).':
      'Le son décodé ({0} s) ne correspond pas au fichier ({1} s).',
  'Decoded audio is not readable: {0}': 'Le son décodé est illisible : {0}',
  'Unexpected error: {0}': 'Erreur inattendue : {0}',
  'File too short': 'Fichier trop court',
  'Unrecognized format': 'Format non reconnu',
  'Truncated or damaged {0} file': 'Fichier {0} tronqué ou abîmé',
  'No valid MP3 frame': 'Aucun bloc MP3 valide',
  'Unreadable AAC stream': 'Flux AAC illisible',
  'FLAC signature missing': 'Signature FLAC absente',
  'FLAC STREAMINFO missing': 'Bloc STREAMINFO du FLAC absent',
  'WAV signature missing': 'Signature WAV absente',
  'WAV fmt block missing': 'Bloc fmt du WAV absent',
  'AIFF signature missing': 'Signature AIFF absente',
  'AIFF COMM block missing': "Bloc COMM de l'AIFF absent",
  'Compressed AIFF ({0})': 'AIFF compressé avec perte ({0})',
  'Compressed WAV (format {0})': 'WAV compressé (format {0})',
  'APE signature missing': 'Signature APE absente',
  'APE header damaged': 'En-tête APE abîmé',
  'moov box missing': 'Bloc moov absent',
  'No audio track': 'Aucune piste audio',
  'Unreadable Ogg stream': 'Flux Ogg illisible',
  'Unsupported Ogg codec': 'Codec Ogg non pris en charge',
  'libmpv could not be loaded: {0}': "libmpv n'a pas pu être chargé : {0}",
  'mpv_create failed': "mpv n'a pas pu démarrer",
  'mpv_initialize: {0}': "mpv n'a pas pu démarrer : {0}",
  'mpv option {0}: {1}': 'Option mpv {0} : {1}',
  'loadfile: {0}': "mpv n'a pas pu ouvrir ce fichier : {0}",
  'mpv could not decode this file: {0}': "mpv n'a pas pu décoder ce fichier : {0}",
  'decoding timed out': 'Le décodage a pris trop de temps',
  'The quality index could not be read; the backup was used.':
      "L'index de qualité n'a pas pu être lu ; sa copie de secours a été utilisée.",
  'The quality index could not be read; it was set aside and analysis restarts.':
      "L'index de qualité n'a pas pu être lu ; il a été mis de côté et l'analyse recommence.",

  // ───── likes and playlists (lib/local_lists) ─────
  'The file of your likes and playlists cannot be read, so it is not overwritten.':
      "Le fichier de vos titres aimés et playlists est illisible : il n'est donc pas remplacé.",
  'Could not save your likes and playlists: {0}':
      "Vos titres aimés et playlists n'ont pas pu être enregistrés : {0}",
  'This playlist no longer exists.': "Cette playlist n'existe plus.",
  'A playlist needs a name.': 'Une playlist doit avoir un nom.',
  'The playlist changed meanwhile. Try again.': 'La playlist a changé entre-temps. Réessayez.',

  // ───── backup and restore (lib/backup) ─────
  'The backup contains an unsafe file name: "{0}".':
      'La sauvegarde contient un nom de fichier dangereux : « {0} ».',
  'The settings file could not be read, so no backup was made. Try again in a moment.':
      "Le fichier des paramètres n'a pas pu être lu : aucune sauvegarde n'a été créée. Réessayez dans un instant.",
  'Could not read {0}: {1}': 'Impossible de lire {0} : {1}',
  'The backup was not written completely (not enough disk space?). It was removed.':
      "La sauvegarde n'a pas été écrite en entier (pas assez de place sur le disque ?). Elle a été supprimée.",
  'The backup could not be read back after it was written. It was removed.':
      "La sauvegarde n'a pas pu être relue après son écriture. Elle a été supprimée.",
  'Could not write the backup: {0}': "La sauvegarde n'a pas pu être écrite : {0}",
  'The background task stopped unexpectedly.': "La tâche en arrière-plan s'est arrêtée sans prévenir.",
  'Could not start the background task: {0}':
      "La tâche en arrière-plan n'a pas pu démarrer : {0}",
  'The backup list of files is damaged.': 'La liste des fichiers de la sauvegarde est abîmée.',
  'The backup list of folders is damaged.': 'La liste des dossiers de la sauvegarde est abîmée.',
  'The backup list of contents is damaged.': 'Le sommaire de la sauvegarde est abîmé.',
  'This file is not a Danon backup.': "Ce fichier n'est pas une sauvegarde Danon.",
  'This backup was made by a newer version of Danon (format {0}). Update Danon to restore it.':
      'Cette sauvegarde vient d\'une version plus récente de Danon (format {0}). Mettez Danon à jour pour la restaurer.',
  'This file is not a readable Danon backup (it may be damaged or incomplete).':
      "Ce fichier n'est pas une sauvegarde Danon lisible (il est peut-être abîmé ou incomplet).",
  'Could not open the file: {0}': "Impossible d'ouvrir le fichier : {0}",
  'Could not write {0}: {1}': "Impossible d'écrire {0} : {1}",
  '"{0}" is damaged inside the backup, so nothing was restored.':
      "« {0} » est abîmé dans la sauvegarde : rien n'a été restauré.",
  'This backup only contains plugins, and they were left out. Nothing was restored.':
      "Cette sauvegarde ne contient que des plugins, et ils ont été écartés. Rien n'a été restauré.",
  'There is nothing to restore in this backup.': "Il n'y a rien à restaurer dans cette sauvegarde.",
  'Choose a folder for the music of this backup.':
      'Choisissez un dossier pour la musique de cette sauvegarde.',
  'Could not create the music folder: {0}': "Le dossier de musique n'a pas pu être créé : {0}",
  'The settings in the backup are damaged, so nothing was restored.':
      "Les paramètres de la sauvegarde sont abîmés : rien n'a été restauré.",
  'The analyses in the backup are damaged, so nothing was restored.':
      "Les analyses de la sauvegarde sont abîmées : rien n'a été restauré.",
  'The likes and playlists in the backup are damaged, so nothing was restored.':
      "Les titres aimés et playlists de la sauvegarde sont abîmés : rien n'a été restauré.",
  'A restore that was not finished was discarded. Your data is unchanged.':
      "Une restauration inachevée a été abandonnée. Vos données n'ont pas changé.",
  'The staged restore was not valid. Your data is unchanged.':
      "La restauration préparée n'était pas valide. Vos données n'ont pas changé.",
  'The restore could not be applied ({0}). Your data is unchanged.':
      "La restauration n'a pas pu être appliquée ({0}). Vos données n'ont pas changé.",
  'The restore could not be applied ({0}). Your data was put back as it was.':
      "La restauration n'a pas pu être appliquée ({0}). Vos données ont été remises comme avant.",

  // ───── updates (lib/update) ─────
  'Updating from inside the app is available on Windows only.':
      "La mise à jour depuis l'application n'existe que sous Windows.",
  'This copy of Danon is not a portable Windows build.':
      "Cette copie de Danon n'est pas une version portable pour Windows.",
  'Danon cannot write into its own folder ({0}), so it cannot update itself there.':
      "Danon ne peut pas écrire dans son propre dossier ({0}) : il ne peut donc pas s'y mettre à jour.",
  'The update failed: {0}': 'La mise à jour a échoué : {0}',
  'Danon was updated, but could not restart by itself. Quit it and open it again.':
      "Danon a été mis à jour, mais n'a pas pu redémarrer tout seul. Quittez-le et rouvrez-le.",
  'The download server sent a broken redirect.':
      'Le serveur de téléchargement a envoyé une redirection incorrecte.',
  'The download was redirected somewhere unexpected ({0}).':
      'Le téléchargement a été redirigé vers un endroit inattendu ({0}).',
  'The download failed (the server answered {0}).':
      'Le téléchargement a échoué (réponse du serveur : {0}).',
  'The download was redirected too many times.':
      'Le téléchargement a été redirigé trop de fois.',
  'The download stopped answering. Check your connection and try again.':
      'Le téléchargement ne répond plus. Vérifiez votre connexion et réessayez.',
  'Could not reach GitHub. Check your connection and try again.':
      'GitHub est injoignable. Vérifiez votre connexion et réessayez.',
  'Could not make a secure connection to GitHub.':
      'Impossible de se connecter à GitHub de façon sécurisée.',
  'The download failed: {0}.': 'Le téléchargement a échoué : {0}.',
  'Could not save the download: {0}.': "Le téléchargement n'a pas pu être enregistré : {0}.",
  'The checksum file is not what was expected.':
      "Le fichier d'empreinte n'est pas celui attendu.",
  'The download is larger than announced.': 'Le téléchargement est plus gros que prévu.',
  'The download is incomplete. Try again.': 'Le téléchargement est incomplet. Réessayez.',
  'The checksum file does not mention the package.':
      "Le fichier d'empreinte ne parle pas de ce paquet.",
  'The published checksums do not agree with each other. Nothing was installed.':
      "Les empreintes publiées ne concordent pas entre elles. Rien n'a été installé.",
  'Could not prepare the download folder: {0}.':
      "Le dossier de téléchargement n'a pas pu être préparé : {0}.",
  'The download does not match its published checksum (SHA-256). Nothing was installed.':
      "Le téléchargement ne correspond pas à son empreinte publiée (SHA-256). Rien n'a été installé.",
  'Too many old copies are still in use. Restart Windows and try again.':
      "Trop d'anciennes copies sont encore utilisées. Redémarrez Windows et réessayez.",
  'This folder does not hold Danon. Nothing was installed.':
      "Ce dossier ne contient pas Danon. Rien n'a été installé.",
  'Could not write into the Danon folder ({0}). Nothing was changed.':
      "Impossible d'écrire dans le dossier de Danon ({0}). Rien n'a changé.",
  'A file of Danon could not be replaced ({0}). Nothing was changed.':
      "Un fichier de Danon n'a pas pu être remplacé ({0}). Rien n'a changé.",
  'A file of Danon could not be replaced ({0}), and not everything could be put back. Download Danon again and unzip it over this folder.':
      "Un fichier de Danon n'a pas pu être remplacé ({0}), et tout n'a pas pu être remis en place. Téléchargez Danon à nouveau et décompressez-le par-dessus ce dossier.",
  'The package contains an unsafe file name: "{0}".':
      'Le paquet contient un nom de fichier dangereux : « {0} ».',
  'The package is damaged. Nothing was installed.':
      "Le paquet est abîmé. Rien n'a été installé.",
  'Could not open the package: {0}.': "Le paquet n'a pas pu être ouvert : {0}.",
  'The package contains a link: "{0}".': 'Le paquet contient un lien : « {0} ».',
  'The package is not a Windows build of Danon ({0} is missing).':
      "Le paquet n'est pas une version de Danon pour Windows ({0} est absent).",
  'Could not unpack the package: {0}.': "Le paquet n'a pas pu être décompressé : {0}.",
};
