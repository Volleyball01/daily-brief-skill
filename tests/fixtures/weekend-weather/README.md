# weekend-weather fixtures

Synthetic tenki.jp 10-day forecast pages (only the parts `scripts/add-weekend-weather.ps1` reads: the
`forecast10days-actab` blocks with date, weather text, high/low and rain probability). Served through the
weather-sources test seam: `tenki_forecast.body` answers every place, `tenki_forecast@forecast_6_30_6200_27220_10days_html.body`
answers 箕面市 only. Values are made up.
