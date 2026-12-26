/// The currency of a country, by its two-letter code. The doctor can change it.
String currencyOf(String country) => switch (country) {
  'AT' ||
  'BE' ||
  'CY' ||
  'DE' ||
  'EE' ||
  'ES' ||
  'FI' ||
  'FR' ||
  'GR' ||
  'HR' ||
  'IE' ||
  'IT' ||
  'LT' ||
  'LU' ||
  'LV' ||
  'MT' ||
  'NL' ||
  'PT' ||
  'SI' ||
  'SK' => 'EUR',
  'BF' || 'BJ' || 'CI' || 'ML' || 'NE' || 'SN' || 'TG' => 'XOF',
  'CM' || 'GA' || 'TD' => 'XAF',
  'AE' => 'AED',
  'AU' => 'AUD',
  'BR' => 'BRL',
  'CA' => 'CAD',
  'CH' => 'CHF',
  'DK' => 'DKK',
  'DZ' => 'DZD',
  'EG' => 'EGP',
  'ET' => 'ETB',
  'GB' => 'GBP',
  'GH' => 'GHS',
  'IN' => 'INR',
  'KE' => 'KES',
  'MA' => 'MAD',
  'MX' => 'MXN',
  'NG' => 'NGN',
  'NO' => 'NOK',
  'PL' => 'PLN',
  'RW' => 'RWF',
  'SA' => 'SAR',
  'SE' => 'SEK',
  'TN' => 'TND',
  'TR' => 'TRY',
  'TZ' => 'TZS',
  'UG' => 'UGX',
  'ZA' => 'ZAR',
  _ => 'USD',
};
