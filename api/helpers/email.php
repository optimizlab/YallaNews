<?php

declare(strict_types=1);

/**
 * YallaNews multilingual email module
 *
 * Requirements:
 * - PHP 7.4+ (PHP 8.x recommended)
 * - Existing ../db.php exposing Database::getInstance()->query(...)
 * - PHP mail() configured by the hosting provider.
 *
 * Images:
 * The publisher-logo URLs below are the exact paths exposed by the YallaNews
 * landing page. SVG display is not supported by every email client, therefore
 * publisher names are also rendered as text.
 *
 * Set YALLANEWS_HERO_IMAGE to a publicly accessible HTTPS JPG/PNG image URL
 * if you have a direct app screenshot/hero image URL. Leave empty otherwise.
 */

if (!defined('EMAIL_FROM')) {
    define('EMAIL_FROM', 'support@inoov.com');
}
if (!defined('EMAIL_FROM_NAME')) {
    define('EMAIL_FROM_NAME', 'YallaNews');
}
if (!defined('EMAIL_SUPPORT')) {
    define('EMAIL_SUPPORT', 'support@inoov.com');
}

require_once __DIR__ . '/../db.php';

const YN_SUPPORTED_LANGUAGES = ['ar', 'en', 'fr', 'tr'];
const YN_DEFAULT_LANGUAGE = 'ar';
const DEFAULT_LANGUAGE = 'ar';

const YN_APP_NAME = 'YallaNews';
const YN_APP_URL = 'https://apps.inoov.com/yallanews/';
const YN_PLAY_STORE_URL = 'https://play.google.com/store/apps/details?id=inoov.app.yallanews';
const YN_BRAND_COLOR = '#bd292e';
const YN_DARK_COLOR = '#242832';

/**
 * Optional direct image URL for a YallaNews app screenshot/hero image.
 * Must be a public HTTPS JPG/PNG URL. Do not use a page URL here.
 */
if (!defined('YALLANEWS_HERO_IMAGE')) {
    define('YALLANEWS_HERO_IMAGE', '');
}

function yn_normalize_language(?string $language): string
{
    $language = strtolower(trim((string)($language ?? YN_DEFAULT_LANGUAGE)));
    return in_array($language, YN_SUPPORTED_LANGUAGES, true)
        ? $language
        : YN_DEFAULT_LANGUAGE;
}

function yn_escape($value): string
{
    return htmlspecialchars((string)$value, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
}

/**
 * Header-safe UTF-8 subject.
 */
function yn_encode_subject(string $subject): string
{
    return '=?UTF-8?B?' . base64_encode($subject) . '?=';
}

/**
 * Optional DB logging. A missing log table must never prevent email delivery.
 */
function log_email(
    ?string $userId,
    string $recipientEmail,
    string $emailType,
    string $subject,
    string $status,
    ?string $errorMessage,
    ?string $language
): void {
    try {
        $db = Database::getInstance();
        $db->query(
            'INSERT INTO yn_email_log
                (user_id, recipient_email, email_type, subject, status, error_message, language, sent_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, NOW())',
            [$userId, $recipientEmail, $emailType, $subject, $status, $errorMessage, $language]
        );
    } catch (Throwable $e) {
        error_log('YallaNews email log error: ' . $e->getMessage());
    }
}

/**
 * Send a multipart/alternative email (plain text + HTML).
 * Returns false on validation or mail transport failure.
 */
function send_email(
    string $to,
    string $subject,
    string $htmlBody,
    string $textBody = '',
    ?string $userId = null,
    string $emailType = 'custom',
    ?string $language = null
): bool {
    $language = yn_normalize_language($language);

    if (!filter_var($to, FILTER_VALIDATE_EMAIL)) {
        error_log('YallaNews email rejected: invalid recipient.');
        log_email($userId, $to, $emailType, $subject, 'failed', 'Invalid recipient email', $language);
        return false;
    }

    // Prevent header injection.
    if (preg_match('/[\r\n]/', $subject)) {
        error_log('YallaNews email rejected: invalid subject header.');
        log_email($userId, $to, $emailType, $subject, 'failed', 'Invalid subject header', $language);
        return false;
    }

    if ($textBody === '') {
        $textBody = trim(html_entity_decode(strip_tags($htmlBody), ENT_QUOTES, 'UTF-8'));
    }

    $boundary = '=_YallaNews_' . bin2hex(random_bytes(16));

    $fromName = '=?UTF-8?B?' . base64_encode(EMAIL_FROM_NAME) . '?=';
    $headers = [
        'MIME-Version: 1.0',
        'From: ' . $fromName . ' <' . EMAIL_FROM . '>',
        'Reply-To: ' . EMAIL_SUPPORT,
        'X-Mailer: PHP/' . PHP_VERSION,
        'Content-Type: multipart/alternative; boundary="' . $boundary . '"',
    ];

    $body  = '--' . $boundary . "\r\n";
    $body .= "Content-Type: text/plain; charset=UTF-8\r\n";
    $body .= "Content-Transfer-Encoding: base64\r\n\r\n";
    $body .= chunk_split(base64_encode($textBody)) . "\r\n";

    $body .= '--' . $boundary . "\r\n";
    $body .= "Content-Type: text/html; charset=UTF-8\r\n";
    $body .= "Content-Transfer-Encoding: base64\r\n\r\n";
    $body .= chunk_split(base64_encode($htmlBody)) . "\r\n";
    $body .= '--' . $boundary . "--\r\n";

    $sent = false;
    $error = null;

    try {
        $sent = mail($to, yn_encode_subject($subject), $body, implode("\r\n", $headers));
        if (!$sent) {
            $error = 'mail() returned false';
        }
    } catch (Throwable $e) {
        $error = $e->getMessage();
        error_log('YallaNews mail exception: ' . $error);
    }

    log_email(
        $userId,
        $to,
        $emailType,
        $subject,
        $sent ? 'sent' : 'failed',
        $error,
        $language
    );

    if (!$sent) {
        error_log('YallaNews email send failed to ' . $to . ' | subject: ' . $subject);
    }

    return $sent;
}

/**
 * Exact publisher-logo paths linked from https://apps.inoov.com/yallanews/.
 * SVG is decorative only; the publisher name remains visible if images are blocked.
 */
function yn_publisher_logos(): array
{
    return [
        'BBC Arabic' => 'https://upload.wikimedia.org/wikipedia/commons/6/65/BBC_logo_%281997-2021%29.svg',
        'El País'     => 'https://apps.inoov.com/yallanews/logos/elpais.png',
        'France 24'  => 'https://upload.wikimedia.org/wikipedia/commons/c/c1/France_24_logo_%282013%29.svg',
        'Al Jazeera' => 'https://apps.inoov.com/yallanews/logos/aljazeera.png',
        'DW'         => 'https://upload.wikimedia.org/wikipedia/commons/6/69/Deutsche_Welle_Logo.svg',
        'Hespress'   => 'https://thumb.wikimedia.org/wikipedia/commons/thumb/8/8c/Hespress-logo.png/500px-Hespress-logo.png',
        'Hesport'    => 'https://apps.inoov.com/yallanews/logos/hesport.png',
        'Hihi2'      => 'https://apps.inoov.com/yallanews/logos/hihi2.png',
        'Hiamag'     => 'https://apps.inoov.com/yallanews/logos/hiamag.png',
        'AITNews'    => 'https://apps.inoov.com/yallanews/logos/aitnews.png',
    ];
}

/**
 * Localized email copy. All dynamic values are escaped only at render time.
 */
function yn_email_content(): array
{
    return [
        'ar' => [
            'welcome' => [
                'subject' => 'أهلاً بك في يلا نيوز | أخبار العالم بين يديك',
                'title' => 'مرحباً بك في عالم يلا نيوز!',
                'subtitle' => 'كل ما يهمك من الأخبار، في مكان واحد.',
                'intro' => 'مرحباً {name}، يسعدنا انضمامك إلى مجتمع يلا نيوز!',
                'paragraphs' => [
                    'مع يلا نيوز، أصبح اكتشاف الأخبار الوطنية والدولية أكثر سهولة. تابع أهم الأحداث من مصادر إعلامية متعددة، واستكشف المواضيع التي تهمك من خلال تجربة قراءة منظمة ومريحة.',
                    'من السياسة والاقتصاد إلى الرياضة والتكنولوجيا والثقافة، ستجد محتوى متنوعاً يساعدك على البقاء قريباً من الأحداث.',
                    'اقرأ ملخصات الأخبار، انتقل إلى المصادر الأصلية، واحفظ المقالات التي تريد العودة إليها لاحقاً.',
                ],
                'features_title' => 'اكتشف ما يمكنك فعله مع يلا نيوز',
                'features' => [
                    'أخبار وطنية ودولية من مصادر إعلامية متعددة.',
                    'تصنيفات متنوعة لاكتشاف الأخبار حسب اهتماماتك.',
                    'ملخصات ذكية تساعدك على فهم أهم النقاط بسرعة.',
                    'حفظ المقالات والعودة إليها دون اتصال بالإنترنت.',
                    'الاستماع إلى المحتوى باستخدام تحويل النص إلى كلام.',
                    'الاطلاع على المصادر الأصلية للأخبار.',
                ],
                'cta' => 'حمّل يلا نيوز الآن',
                'closing' => 'نتمنى لك تجربة إخبارية ممتعة ومفيدة!',
            ],
            'marketing' => [
                'subject' => 'الأخبار التي تهمك أصبحت أقرب إليك مع يلا نيوز',
                'title' => 'العالم يتغير كل يوم... ابقَ على اطلاع!',
                'subtitle' => 'اكتشف الأخبار. افهم الأحداث. تابع ما يهمك.',
                'intro' => 'هل تبحث عن طريقة أسهل لمتابعة أهم الأخبار دون التنقل بين عشرات المواقع؟',
                'paragraphs' => [
                    'يلا نيوز يجمع لك تجربة اكتشاف الأخبار وقراءتها في تطبيق واحد. تابع المستجدات الوطنية والدولية، واكتشف ما يحدث في السياسة والاقتصاد والرياضة والتكنولوجيا والثقافة والمزيد.',
                    'لا تتوقف عند العناوين فقط! استفد من الملخصات الإخبارية للتعرف على أبرز النقاط، ثم انتقل إلى المقال الأصلي عندما ترغب في قراءة التفاصيل.',
                    'خصص وقتك بالطريقة التي تناسبك: احفظ المقالات المفضلة، اقرأ المحتوى المحفوظ دون اتصال، أو استمع إلى النصوص أثناء انشغالك.',
                ],
                'features_title' => 'لماذا تختار يلا نيوز؟',
                'features' => [
                    'مصادر إخبارية متعددة في تجربة موحدة.',
                    'متابعة الأخبار المحلية والعالمية.',
                    'ملخصات إخبارية ذكية.',
                    'اكتشاف المحتوى حسب التصنيفات والمواضيع.',
                    'القراءة دون اتصال للمحتوى المحفوظ.',
                    'تحويل المقالات إلى تجربة استماع.',
                ],
                'cta' => 'اكتشف يلا نيوز على Google Play',
                'closing' => 'يلا نيوز، لأن البقاء على اطلاع يجب أن يكون أسهل.',
            ],
            'thanks' => [
                'subject' => 'شكراً لثقتك في يلا نيوز',
                'title' => 'شكراً لأنك جزء من مجتمعنا!',
                'subtitle' => 'وجودك معنا يجعل رحلتنا أكثر قيمة.',
                'intro' => 'مرحباً {name}، شكراً لاختيارك يلا نيوز وثقتك في تطبيقنا.',
                'paragraphs' => [
                    'نحن في INOOV Software Engineering نعمل على تطوير تجربة إخبارية تجمع بين سهولة الاستخدام وتنوع المصادر والميزات المفيدة.',
                    'نسعى باستمرار إلى تحسين التطبيق وإضافة مزايا تساعدك على اكتشاف الأخبار وقراءتها والاستماع إليها بطريقة أفضل.',
                    'رأيك يهمنا! ملاحظاتك واقتراحاتك تساعدنا على تطوير يلا نيوز ليكون أقرب إلى احتياجاتك.',
                ],
                'features_title' => 'استمتع بتجربتك',
                'features' => [
                    'اكتشف الأخبار والمواضيع الجديدة.',
                    'تابع اهتماماتك من مكان واحد.',
                    'احفظ المقالات المهمة.',
                    'اقرأ واستمع في الوقت الذي يناسبك.',
                ],
                'cta' => 'افتح يلا نيوز',
                'closing' => 'شكراً لك، ونتمنى لك يوماً مليئاً بالمعرفة!',
            ],
        ],

        'en' => [
            'welcome' => [
                'subject' => 'Welcome to YallaNews | Your News, Your World',
                'title' => 'Welcome to YallaNews!',
                'subtitle' => 'Your world of news, all in one place.',
                'intro' => 'Hello {name}, we are delighted to welcome you to the YallaNews community!',
                'paragraphs' => [
                    'Discover a simpler way to follow national and international news. YallaNews brings together stories from multiple publishers in an organized and convenient reading experience.',
                    'From politics and business to sports, technology and culture, explore topics that keep you connected to what is happening around the world.',
                    'Read news summaries, visit original publishers and save articles you want to revisit later.',
                ],
                'features_title' => 'Discover what YallaNews offers',
                'features' => [
                    'National and international news from multiple publishers.',
                    'Organized categories to explore your interests.',
                    'Smart summaries to understand key points faster.',
                    'Save articles and access them offline.',
                    'Listen to content with text-to-speech.',
                    'Access original news publishers and sources.',
                ],
                'cta' => 'GET YALLANEWS NOW',
                'closing' => 'Enjoy a smarter, more convenient way to stay informed.',
            ],
            'marketing' => [
                'subject' => 'Your World. Your News. Discover YallaNews.',
                'title' => 'The world never stops. Stay informed!',
                'subtitle' => 'Discover stories. Understand events. Follow what matters.',
                'intro' => 'Looking for an easier way to follow the news without switching between dozens of websites?',
                'paragraphs' => [
                    'YallaNews brings news discovery and reading together in one application. Explore national and international coverage across politics, business, sports, technology, culture and more.',
                    'Go beyond headlines. Use news summaries to quickly understand the key points, then explore the original article whenever you want more details.',
                    'Make news fit your lifestyle. Save favorite articles, read saved content offline and listen with text-to-speech while you are on the move.',
                ],
                'features_title' => 'Why discover YallaNews?',
                'features' => [
                    'Multiple news publishers in one experience.',
                    'National and international coverage.',
                    'Smart news summaries.',
                    'Explore stories through categories and topics.',
                    'Offline access to saved articles.',
                    'Listen to written content with text-to-speech.',
                ],
                'cta' => 'DISCOVER YALLANEWS ON GOOGLE PLAY',
                'closing' => 'YallaNews. Because staying informed should be easier.',
            ],
            'thanks' => [
                'subject' => 'Thank you for being part of YallaNews',
                'title' => 'Thank you for choosing us!',
                'subtitle' => 'We are glad to have you in our community.',
                'intro' => 'Hello {name}, thank you for trusting YallaNews and being part of our journey.',
                'paragraphs' => [
                    'At INOOV Software Engineering, we are committed to building a news experience that combines simplicity, diverse sources and useful features.',
                    'We continuously work to improve the application and make discovering, reading and listening to news more convenient.',
                    'Your feedback matters. Your ideas and suggestions help us make YallaNews better for everyone.',
                ],
                'features_title' => 'Make the most of your experience',
                'features' => [
                    'Discover new stories and topics.',
                    'Follow your interests in one place.',
                    'Save important articles.',
                    'Read and listen whenever it suits you.',
                ],
                'cta' => 'OPEN YALLANEWS',
                'closing' => 'Thank you for being with us. Stay curious and stay informed!',
            ],
        ],

        'fr' => [
            'welcome' => [
                'subject' => 'Bienvenue sur YallaNews | Toute votre actualité',
                'title' => 'Bienvenue dans l’univers YallaNews !',
                'subtitle' => 'Toute votre actualité, au même endroit.',
                'intro' => 'Bonjour {name}, nous sommes ravis de vous accueillir dans la communauté YallaNews !',
                'paragraphs' => [
                    'Découvrez une manière plus simple de suivre l’actualité nationale et internationale. YallaNews rassemble des articles provenant de plusieurs médias dans une expérience de lecture organisée et agréable.',
                    'Politique, économie, sport, technologie ou culture : explorez les sujets qui vous intéressent et restez connecté à l’actualité.',
                    'Consultez les résumés, accédez aux publications originales et enregistrez les articles que vous souhaitez retrouver plus tard.',
                ],
                'features_title' => 'Découvrez les fonctionnalités de YallaNews',
                'features' => [
                    'Actualités nationales et internationales.',
                    'Catégories organisées selon vos centres d’intérêt.',
                    'Résumés intelligents pour comprendre rapidement.',
                    'Articles enregistrés et consultation hors ligne.',
                    'Écoute des contenus grâce à la synthèse vocale.',
                    'Accès aux sources et publications originales.',
                ],
                'cta' => 'TÉLÉCHARGER YALLANEWS',
                'closing' => 'Nous vous souhaitons une excellente expérience d’information !',
            ],
            'marketing' => [
                'subject' => 'Restez informé avec YallaNews',
                'title' => 'Le monde évolue. Ne manquez rien !',
                'subtitle' => 'Découvrez. Comprenez. Restez informé.',
                'intro' => 'Et si vous pouviez suivre l’actualité sans passer d’un site à un autre ?',
                'paragraphs' => [
                    'YallaNews rassemble la découverte et la lecture de l’actualité dans une seule application. Explorez les informations nationales et internationales : politique, économie, sport, technologie, culture et bien plus encore.',
                    'Allez au-delà des titres. Consultez des résumés pour comprendre rapidement les points essentiels, puis accédez à l’article original pour approfondir le sujet.',
                    'Adaptez l’information à votre quotidien : enregistrez vos articles préférés, consultez-les hors connexion et écoutez les contenus grâce à la synthèse vocale.',
                ],
                'features_title' => 'Pourquoi découvrir YallaNews ?',
                'features' => [
                    'Plusieurs médias réunis dans une seule expérience.',
                    'Actualités nationales et internationales.',
                    'Résumés intelligents de l’actualité.',
                    'Découverte par catégories et thématiques.',
                    'Lecture hors connexion des articles enregistrés.',
                    'Écoute des articles grâce à la synthèse vocale.',
                ],
                'cta' => 'DÉCOUVRIR YALLANEWS SUR GOOGLE PLAY',
                'closing' => 'YallaNews. Parce que s’informer devrait être plus simple.',
            ],
            'thanks' => [
                'subject' => 'Merci de faire partie de YallaNews',
                'title' => 'Merci de nous avoir choisis !',
                'subtitle' => 'Votre présence compte pour notre communauté.',
                'intro' => 'Bonjour {name}, merci pour votre confiance envers YallaNews.',
                'paragraphs' => [
                    'Chez INOOV Software Engineering, nous souhaitons proposer une expérience d’information qui associe simplicité, diversité des sources et fonctionnalités utiles.',
                    'Nous travaillons continuellement à améliorer l’application pour découvrir, lire et écouter l’actualité plus facilement.',
                    'Votre avis compte. Vos remarques et suggestions nous aident à faire évoluer YallaNews.',
                ],
                'features_title' => 'Profitez pleinement de votre expérience',
                'features' => [
                    'Découvrez de nouveaux articles.',
                    'Suivez les sujets qui vous intéressent.',
                    'Enregistrez vos articles importants.',
                    'Lisez et écoutez à votre rythme.',
                ],
                'cta' => 'OUVRIR YALLANEWS',
                'closing' => 'Merci de nous accompagner. Bonne lecture !',
            ],
        ],

        'tr' => [
            'welcome' => [
                'subject' => 'YallaNews’e hoş geldiniz!',
                'title' => 'YallaNews dünyasına hoş geldiniz!',
                'subtitle' => 'Tüm haberleriniz tek bir yerde.',
                'intro' => 'Merhaba {name}, YallaNews topluluğuna katıldığınız için çok mutluyuz!',
                'paragraphs' => [
                    'Ulusal ve uluslararası haberleri takip etmenin daha kolay bir yolunu keşfedin. YallaNews, farklı yayın kaynaklarından haberleri düzenli ve kullanışlı bir okuma deneyiminde bir araya getirir.',
                    'Siyasetten ekonomiye, spordan teknolojiye ve kültüre kadar ilginizi çeken konuları keşfedin.',
                    'Haber özetlerini okuyun, orijinal yayınlara ulaşın ve daha sonra okumak istediğiniz makaleleri kaydedin.',
                ],
                'features_title' => 'YallaNews özelliklerini keşfedin',
                'features' => [
                    'Ulusal ve uluslararası haberler.',
                    'İlgi alanlarınıza göre kategoriler.',
                    'Önemli bilgileri hızlıca anlamak için akıllı özetler.',
                    'Kaydedilen makaleler ve çevrimdışı okuma.',
                    'Metinden sese dönüştürme ile dinleme.',
                    'Orijinal haber kaynaklarına erişim.',
                ],
                'cta' => 'YALLANEWS’İ ŞİMDİ İNDİRİN',
                'closing' => 'Keyifli ve kolay bir haber deneyimi dileriz!',
            ],
            'marketing' => [
                'subject' => 'YallaNews ile dünyadan haberdar olun',
                'title' => 'Dünya değişiyor. Gündemden uzak kalmayın!',
                'subtitle' => 'Keşfedin. Anlayın. Takipte kalın.',
                'intro' => 'Onlarca farklı web sitesi arasında dolaşmadan gündemi takip etmek ister misiniz?',
                'paragraphs' => [
                    'YallaNews, haber keşfetme ve okuma deneyimini tek bir uygulamada bir araya getirir. Siyaset, ekonomi, spor, teknoloji, kültür ve daha birçok alanda ulusal ve uluslararası haberleri keşfedin.',
                    'Sadece başlıklarla yetinmeyin. Önemli noktaları daha hızlı anlamak için haber özetlerini inceleyin ve daha fazla bilgi için orijinal makaleye ulaşın.',
                    'Haberleri yaşam tarzınıza uyarlayın: Makaleleri kaydedin, çevrimdışı okuyun ve metinden sese özelliğiyle dinleyin.',
                ],
                'features_title' => 'Neden YallaNews?',
                'features' => [
                    'Birden fazla haber kaynağı tek bir deneyimde.',
                    'Ulusal ve uluslararası haberler.',
                    'Akıllı haber özetleri.',
                    'Kategori ve konulara göre keşif.',
                    'Kaydedilen makaleleri çevrimdışı okuma.',
                    'Metinden sese ile haberleri dinleme.',
                ],
                'cta' => 'GOOGLE PLAY’DE YALLANEWS’İ KEŞFEDİN',
                'closing' => 'YallaNews. Haberdar olmak artık daha kolay.',
            ],
            'thanks' => [
                'subject' => 'YallaNews ailesinin bir parçası olduğunuz için teşekkürler',
                'title' => 'Bizi tercih ettiğiniz için teşekkür ederiz!',
                'subtitle' => 'Topluluğumuzda olduğunuz için mutluyuz.',
                'intro' => 'Merhaba {name}, YallaNews’e güvendiğiniz için teşekkür ederiz.',
                'paragraphs' => [
                    'INOOV Software Engineering olarak sadelik, farklı haber kaynakları ve kullanışlı özellikleri bir araya getiren bir haber deneyimi sunmayı hedefliyoruz.',
                    'Uygulamayı geliştirmek ve haberleri keşfetmenizi, okumanızı ve dinlemenizi kolaylaştıracak özellikler sunmak için çalışıyoruz.',
                    'Görüşleriniz bizim için değerli. Önerileriniz YallaNews’i daha iyi hale getirmemize yardımcı oluyor.',
                ],
                'features_title' => 'Deneyiminizin keyfini çıkarın',
                'features' => [
                    'Yeni haberleri keşfedin.',
                    'İlginizi çeken konuları takip edin.',
                    'Önemli makalelerinizi kaydedin.',
                    'Dilediğiniz zaman okuyun ve dinleyin.',
                ],
                'cta' => 'YALLANEWS’İ AÇIN',
                'closing' => 'Bizimle olduğunuz için teşekkür ederiz!',
            ],
        ],
    ];
}

/**
 * Render one email type for one language.
 *
 * @param string $type welcome|marketing|thanks
 * @param string $language ar|en|fr|tr
 * @param string $displayName User's unescaped display name
 * @param string|null $unsubscribeUrl Marketing unsubscribe URL, if available
 */
function render_email_template(
    string $language,
    string $displayName,
    string $appName = YN_APP_NAME,
    string $type = 'welcome',
    ?string $unsubscribeUrl = null
): array {
    $lang = yn_normalize_language($language);
    $content = yn_email_content();
    $data = $content[$lang][$type] ?? $content[YN_DEFAULT_LANGUAGE]['welcome'];

    $isRtl = $lang === 'ar';
    $dir = $isRtl ? 'rtl' : 'ltr';
    $align = $isRtl ? 'right' : 'left';

    $fallbackName = [
        'ar' => 'صديقنا',
        'en' => 'there',
        'fr' => 'cher utilisateur',
        'tr' => 'değerli kullanıcımız',
    ][$lang];

    $displayName = trim($displayName) !== '' ? trim($displayName) : $fallbackName;
    $safeName = yn_escape($displayName);
    $safeAppName = yn_escape($appName);

    $intro = str_replace('{name}', $safeName, yn_escape($data['intro']));

    $labels = [
        'ar' => [
            'footer' => 'أخبار العالم بين يديك.',
            'website' => 'الموقع الرسمي',
            'download' => 'حمّل التطبيق',
            'sources' => 'مصادر إخبارية متنوعة',
            'sources_desc' => 'اكتشف الأخبار من مجموعة متنوعة من الناشرين',
            'contact' => 'تواصل معنا',
            'unsubscribe' => 'إلغاء الاشتراك في الرسائل التسويقية',
            'copyright' => 'جميع الحقوق محفوظة.',
            'web_view' => 'زيارة الموقع',
        ],
        'en' => [
            'footer' => 'Your world of news, all in one place.',
            'website' => 'Official website',
            'download' => 'Download the app',
            'sources' => 'News from a range of publishers',
            'sources_desc' => 'Explore stories from different news publishers',
            'contact' => 'Contact us',
            'unsubscribe' => 'Unsubscribe from marketing emails',
            'copyright' => 'All rights reserved.',
            'web_view' => 'Visit website',
        ],
        'fr' => [
            'footer' => 'Toute votre actualité, au même endroit.',
            'website' => 'Site officiel',
            'download' => 'Télécharger l’application',
            'sources' => 'Une diversité de médias',
            'sources_desc' => 'Découvrez des articles de différents éditeurs',
            'contact' => 'Nous contacter',
            'unsubscribe' => 'Se désabonner des emails marketing',
            'copyright' => 'Tous droits réservés.',
            'web_view' => 'Visiter le site',
        ],
        'tr' => [
            'footer' => 'Tüm haberleriniz tek bir yerde.',
            'website' => 'Resmî web sitesi',
            'download' => 'Uygulamayı indirin',
            'sources' => 'Farklı haber yayıncıları',
            'sources_desc' => 'Farklı yayınlardan haberleri keşfedin',
            'contact' => 'İletişim',
            'unsubscribe' => 'Pazarlama e-postalarından ayrıl',
            'copyright' => 'Tüm hakları saklıdır.',
            'web_view' => 'Web sitesini ziyaret et',
        ],
    ][$lang];

    $appUrl = YN_APP_URL;
    $playUrl = YN_PLAY_STORE_URL;
    $ctaUrl = $type === 'thanks' ? $appUrl : $playUrl;
    $brand = YN_BRAND_COLOR;
    $dark = YN_DARK_COLOR;

    $paragraphsHtml = '';
    foreach ($data['paragraphs'] as $paragraph) {
        $paragraphsHtml .= '<p style="margin:0 0 15px;font-size:15px;line-height:1.9;color:#50545d;text-align:' .
            $align . ';">' . yn_escape($paragraph) . '</p>';
    }

    $featuresHtml = '';
    foreach ($data['features'] as $feature) {
        $featuresHtml .= '<tr><td style="padding:10px 12px;border-bottom:1px solid #eeeeee;color:#414650;font-size:14px;line-height:1.8;text-align:' .
            $align . ';"><span style="color:' . $brand . ';font-weight:bold;">&#10003;</span>&nbsp; ' .
            yn_escape($feature) . '</td></tr>';
    }

    // Publisher names remain visible if a mail client blocks SVG/images.
    $logoRows = '';
    $logos = yn_publisher_logos();
    foreach (array_chunk($logos, 4, true) as $chunk) {
        $logoRows .= '<tr>';
        foreach ($chunk as $publisher => $url) {
            $logoRows .= '<td width="25%" align="center" valign="middle" style="padding:8px 6px;background:#f3f4f6;border-radius:8px;" bgcolor="#f3f4f6">' .
                '<img src="' . yn_escape($url) . '" alt="' . yn_escape($publisher) .
                '" width="64" height="24" style="display:block;width:64px;height:24px;border:0;margin:0 auto;" hspace="4" vspace="4" align="absmiddle">' .
                '<div style="margin-top:4px;"><span style="font-size:11px;color:#1f2937;font-weight:bold;display:block;">' .
                yn_escape($publisher) . '</span></div></td>';
        }
        // Fill incomplete last row to preserve the four-column layout.
        for ($i = count($chunk); $i < 4; $i++) {
            $logoRows .= '<td width="25%" style="padding:8px 6px;">&nbsp;</td>';
        }
        $logoRows .= '</tr>';
    }

    $heroHtml = '';
    $heroUrl = trim((string)YALLANEWS_HERO_IMAGE);
    if ($heroUrl !== '' && filter_var($heroUrl, FILTER_VALIDATE_URL) && strpos(strtolower($heroUrl), 'https://') === 0) {
        $heroHtml = '<tr><td style="padding:0 25px 8px;">' .
            '<img src="' . yn_escape($heroUrl) . '" alt="YallaNews app preview" width="550" ' .
            'style="display:block;width:100%;max-width:550px;height:auto;border:0;border-radius:12px;">' .
            '</td></tr>';
    }

    $unsubscribeHtml = '';
    $unsubscribeText = '';
    if (
        $type === 'marketing' && $unsubscribeUrl !== '' &&
        filter_var($unsubscribeUrl, FILTER_VALIDATE_URL) &&
        strpos(strtolower($unsubscribeUrl), 'https://') === 0
    ) {
        $unsubscribeHtml = '<p style="margin:16px 0 0;font-size:11px;"><a href="' .
            yn_escape($unsubscribeUrl) . '" style="color:#aaaaaa;text-decoration:underline;">' .
            yn_escape($labels['unsubscribe']) . '</a></p>';
        $unsubscribeText = "\n" . $labels['unsubscribe'] . ": " . $unsubscribeUrl . "\n";
    }

    $html = '<!doctype html>
<html lang="' . yn_escape($lang) . '" dir="' . $dir . '">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light">
<meta name="supported-color-schemes" content="light">
<title>' . $safeAppName . '</title>
</head>
<body style="margin:0;padding:0;background:#f1f2f4;font-family:Arial,Tahoma,sans-serif;direction:' . $dir . ';">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#f1f2f4;">
<tr><td align="center" style="padding:24px 10px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:600px;background:#ffffff;border-radius:14px;overflow:hidden;">
<tr><td align="center" style="padding:25px 20px 20px;">
<a href="' . yn_escape($appUrl) . '" style="text-decoration:none;color:' . $dark . ';font-size:34px;font-weight:800;letter-spacing:-1px;">Yalla<span style="color:' . $brand . ';">News</span></a>
<p style="margin:7px 0 0;font-size:12px;color:#888888;">' . yn_escape($labels['footer']) . '</p>
</td></tr>
<tr><td height="5" style="background:' . $brand . ';height:5px;font-size:0;line-height:0;">&nbsp;</td></tr>
<tr><td style="padding:30px 28px 12px;">
<h1 style="margin:0 0 9px;color:' . $dark . ';font-size:26px;line-height:1.5;font-weight:800;text-align:' . $align . ';">' . yn_escape($data['title']) . '</h1>
<p style="color:' . $brand . ';font-size:16px;line-height:1.7;font-weight:bold;margin:0 0 21px;text-align:' . $align . ';">' . yn_escape($data['subtitle']) . '</p>
<p style="margin:0 0 17px;color:#343943;font-size:16px;line-height:1.9;font-weight:bold;text-align:' . $align . ';">' . $intro . '</p>
' . $paragraphsHtml . '
</td></tr>
' . $heroHtml . '
<tr><td style="padding:14px 28px 25px;">
<h2 style="color:' . $dark . ';font-size:19px;margin:0 0 15px;text-align:' . $align . ';">' . yn_escape($data['features_title']) . '</h2>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="border:1px solid #eeeeee;border-radius:10px;">' . $featuresHtml . '</table>
</td></tr>
<tr><td style="background:#fafafa;padding:22px 18px;border-top:1px solid #eeeeee;border-bottom:1px solid #eeeeee;">
<h2 style="text-align:center;color:' . $dark . ';font-size:17px;margin:0 0 6px;">' . yn_escape($labels['sources']) . '</h2>
<p style="text-align:center;color:#888888;font-size:12px;margin:0 0 12px;">' . yn_escape($labels['sources_desc']) . '</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">' . $logoRows . '</table>
</td></tr>
<tr><td align="center" style="padding:29px 20px 31px;">
<p style="color:#414650;font-size:15px;line-height:1.8;margin:0 0 19px;text-align:center;">' . yn_escape($data['closing']) . '</p>
<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td align="center" bgcolor="' . $brand . '" style="border-radius:9px;">
<a href="' . yn_escape($ctaUrl) . '" style="display:inline-block;padding:16px 27px;color:#ffffff;font-size:14px;font-weight:bold;text-decoration:none;border-radius:9px;">' . yn_escape($data['cta']) . '</a>
</td></tr></table>
<p style="margin:18px 0 0;"><a href="' . yn_escape($appUrl) . '" style="color:' . $brand . ';font-size:13px;font-weight:bold;text-decoration:none;">' . yn_escape($labels['website']) . '</a></p>
<p style="margin:10px 0 0;"><a href="' . yn_escape($playUrl) . '" style="color:#555555;font-size:12px;text-decoration:underline;">' . yn_escape($labels['download']) . '</a></p>
</td></tr>
<tr><td align="center" style="background:' . $dark . ';padding:25px 20px;">
<p style="margin:0 0 8px;font-size:18px;font-weight:bold;color:#ffffff;">YallaNews</p>
<p style="margin:0 0 16px;color:#cccccc;font-size:12px;line-height:1.8;">' . yn_escape($labels['footer']) . '</p>
<a href="mailto:' . yn_escape(EMAIL_SUPPORT) . '" style="color:#ffffff;font-size:12px;text-decoration:underline;">' . yn_escape($labels['contact']) . ': ' . yn_escape(EMAIL_SUPPORT) . '</a>
<p style="color:#aaaaaa;font-size:11px;margin:17px 0 0;line-height:1.7;">&copy; ' . date('Y') . ' INOOV Software Engineering<br>' . yn_escape($labels['copyright']) . '</p>
' . $unsubscribeHtml . '
</td></tr>
</table>
</td></tr></table>
</body></html>';

    $text = $data['title'] . "\n" . $data['subtitle'] . "\n\n" .
        html_entity_decode(strip_tags($intro), ENT_QUOTES, 'UTF-8') . "\n\n";

    foreach ($data['paragraphs'] as $paragraph) {
        $text .= $paragraph . "\n\n";
    }

    $text .= $data['features_title'] . "\n";
    foreach ($data['features'] as $feature) {
        $text .= "- " . $feature . "\n";
    }

    $text .= "\n" . $data['closing'] . "\n\n" .
        $data['cta'] . ": " . $ctaUrl . "\n" .
        $labels['website'] . ": " . $appUrl . "\n" .
        $labels['download'] . ": " . $playUrl . "\n" .
        $labels['contact'] . ": " . EMAIL_SUPPORT . "\n" .
        "INOOV Software Engineering\n" .
        $unsubscribeText;

    return [
        'subject' => $data['subject'],
        'html' => $html,
        'text' => $text,
    ];
}

/**
 * Backwards-compatible public builder.
 * Keeps the original call pattern: welcome_email_template($language, $name)
 * returns all three templates indexed by welcome, marketing and thanks.
 */
function welcome_email_template(
    string $language,
    string $displayName,
    string $appName = YN_APP_NAME,
    ?string $unsubscribeUrl = null
): array {
    $templates = [];
    foreach (['welcome', 'marketing', 'thanks'] as $type) {
        $templates[$type] = render_email_template(
            $language,
            $displayName,
            $appName,
            $type,
            $unsubscribeUrl
        );
    }
    return $templates;
}

/**
 * Alias for callers that prefer an explicit builder name.
 */
function get_email_templates(
    string $language,
    string $displayName,
    ?string $unsubscribeUrl = null
): array {
    return welcome_email_template($language, $displayName, YN_APP_NAME, $unsubscribeUrl);
}

/**
 * Send onboarding email(s).
 *
 * Marketing email is NOT sent unless $marketingConsent is explicitly true.
 * This prevents sending promotional email to users who only registered.
 *
 * Welcome is sent by default. The optional thank-you email can be enabled
 * separately if your product flow really needs it.
 */
function send_onboarding_emails(
    string $email,
    string $displayName,
    string $language,
    ?string $userId = null,
    bool $marketingConsent = false,
    bool $sendThanks = false,
    ?string $unsubscribeUrl = null
): void {
    $language = yn_normalize_language($language);
    $types = ['welcome'];

    if ($sendThanks) {
        $types[] = 'thanks';
    }
    if ($marketingConsent) {
        $types[] = 'marketing';
    }

    foreach ($types as $type) {
        try {
            $template = render_email_template(
                $language,
                $displayName,
                YN_APP_NAME,
                $type,
                $unsubscribeUrl
            );

            send_email(
                $email,
                $template['subject'],
                $template['html'],
                $template['text'],
                $userId,
                $type,
                $language
            );
        } catch (Throwable $e) {
            error_log('YallaNews onboarding email error (' . $type . '): ' . $e->getMessage());
        }
    }
}
