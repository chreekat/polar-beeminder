{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Data.Aeson (eitherDecode)
import Data.Aeson.Types (parseEither)
import Data.Time
import Test.QuickCheck
import Test.Tasty
import Test.Tasty.HUnit
import Test.Tasty.QuickCheck (testProperty)

import PolarBeeminder

main :: IO ()
main =
    defaultMain $
        testGroup
            "polar-beeminder"
            [ testCase "Polar's documented example parses, offset and all" $
                fmap
                    (map (\n -> (n.wakeDate, zonedTimeToLocalTime n.sleepStart, timeZoneMinutes (zonedTimeZone n.sleepStart))))
                    parsedExample
                    @?= Right [(fromGregorian 2020 1 1, LocalTime (fromGregorian 2020 1 1) (TimeOfDay 0 39 7), 180)]
            , testGroup
                "a 23:30 bedtime"
                [ testCase "23:30 the evening before is early" $ judge (hm 23 30) (-1) (hm 23 30) 0 @?= Early
                , testCase "23:31 the evening before is late" $ judge (hm 23 30) (-1) (hm 23 31) 0 @?= Late
                , testCase "00:10 on the wake date is late" $ judge (hm 23 30) 0 (hm 0 10) 0 @?= Late
                ]
            , testGroup
                "a 00:30 bedtime"
                [ testCase "23:00 the evening before is early" $ judge (hm 0 30) (-1) (hm 23 0) 0 @?= Early
                , testCase "00:30 on the wake date is early" $ judge (hm 0 30) 0 (hm 0 30) 0 @?= Early
                , testCase "00:45 on the wake date is late" $ judge (hm 0 30) 0 (hm 0 45) 0 @?= Late
                ]
            , testProperty "falling asleep earlier never turns an early night late" $
                \(Bedtime b) s1 s2 ->
                    let (early, late) = if s1.minute <= s2.minute then (s1, s2) else (s2, s1)
                     in verdict b (night late) == Late || verdict b (night early) == Early
            , testProperty "the watch's UTC offset doesn't change a night's verdict" $
                \(Bedtime b) s (Offset o) -> verdict b (night s) == verdict b (night s{offset = o})
            , testCase "a datapoint is keyed by the wake date" $
                datapoint (hm 23 30) (night (Start (-30) 60))
                    @?= Datapoint
                        { daystamp = "20261215"
                        , value = 1
                        , comment = "asleep 23:30 (via Polar)"
                        , requestId = "polar20261215"
                        }
            , testCase "Beeminder's answer to an identical resend is a duplicate, not a refusal" $
                answer 422 "{\"errors\":\"Duplicate request\"}" @?= Duplicate
            , testCase "recent keeps nights up to the lookback, inclusive" $
                map (.wakeDate) (recent (fromGregorian 2026 12 15) 3 [onDay 11, onDay 12, onDay 15])
                    @?= [fromGregorian 2026 12 12, fromGregorian 2026 12 15]
            ]
    where
        parsedExample =
            eitherDecode
                "{\"nights\": [{\"polar_user\": \"https://www.polaraccesslink/v3/users/1\", \"date\": \"2020-01-01\",\
                \ \"sleep_start_time\": \"2020-01-01T00:39:07+03:00\", \"sleep_end_time\": \"2020-01-01T09:19:37+03:00\"}]}"
                >>= parseEither parseNights
        onDay d = Night (fromGregorian 2026 12 d) (ZonedTime (LocalTime (fromGregorian 2026 12 d) midnight) utc)

hm :: Int -> Int -> TimeOfDay
hm h m = TimeOfDay h m 0

-- | The verdict for a night that started on the given day relative to the wake date, at the given time.
judge :: TimeOfDay -> Integer -> TimeOfDay -> Int -> Verdict
judge bedtime day start o =
    verdict bedtime (Night wake (ZonedTime (LocalTime (addDays day wake) start) (minutesToTimeZone o)))

wake :: Day
wake = fromGregorian 2026 12 15

-- | A sleep start between noon before the wake date and noon on it.
data Start = Start
    { minute :: Int
      -- ^ local minutes from midnight starting the wake date, in [-720, 720)
    , offset :: Int
      -- ^ UTC offset in minutes
    }
    deriving (Eq, Show)

instance Arbitrary Start where
    arbitrary = Start <$> chooseInt (-720, 719) <*> (unOffset <$> arbitrary)
    shrink (Start m o) = [Start m' o | m' <- shrink m] ++ [Start m o' | Offset o' <- shrink (Offset o)]

night :: Start -> Night
night s =
    Night
        wake
        ( ZonedTime
            (LocalTime (addDays d wake) (timeToTimeOfDay (secondsToDiffTime (60 * toInteger t))))
            (minutesToTimeZone s.offset)
        )
    where
        (d, t) = toInteger s.minute `divMod` 1440

-- | A UTC offset in minutes, as watches record them: from -12:00 to +14:00.
newtype Offset = Offset{unOffset :: Int}
    deriving (Eq, Show)

instance Arbitrary Offset where
    arbitrary = Offset <$> chooseInt (-720, 840)
    shrink (Offset o) = Offset <$> shrink o

newtype Bedtime = Bedtime TimeOfDay
    deriving (Eq, Show)

instance Arbitrary Bedtime where
    arbitrary = Bedtime . toTime <$> chooseInt (0, 1439)
    shrink (Bedtime t) = Bedtime . toTime <$> shrink (todHour t * 60 + todMin t)

toTime :: Int -> TimeOfDay
toTime m = TimeOfDay (m `div` 60) (m `mod` 60) 0
