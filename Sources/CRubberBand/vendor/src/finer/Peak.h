/* -*- c-basic-offset: 4 indent-tabs-mode: nil -*-  vi:set ts=8 sts=4 sw=4: */

/*
    Rubber Band Library
    An audio time-stretching and pitch-shifting library.
    Copyright 2007-2024 Particular Programs Ltd.

    This program is free software; you can redistribute it and/or
    modify it under the terms of the GNU General Public License as
    published by the Free Software Foundation; either version 2 of the
    License, or (at your option) any later version.  See the file
    COPYING included with this distribution for more information.

    Alternatively, if you have a valid commercial licence for the
    Rubber Band Library obtained by agreement with the copyright
    holders, you may redistribute and/or modify it under the terms
    described in that licence.

    If you wish to distribute code using the Rubber Band Library
    under terms other than those of the GNU General Public License,
    you must obtain a valid commercial licence before doing so.
*/

#ifndef RUBBERBAND_PEAK_H
#define RUBBERBAND_PEAK_H

#include <vector>

namespace RubberBand
{

template <typename T, typename GreaterThan = std::greater<T>>
class Peak
{
public:
    /** Peak picker for array of length n. This allocates on
        construction an internal buffer for temporary values, to be
        used within the peak-picking functions, so that it does not
        have to allocate when used. It does not have persistent state.
    */
    Peak(int n) :
        m_n(n),
        m_locations(n, 0) { }

    /** Find the nearest peak to each bin, and optionally the next
        highest peak above each bin, within an array v, where a peak
        is a value greater than the p nearest neighbours on each
        side. The array must have length n where n is the size passed
        the the constructor.
    */
    void findNearestAndNextPeaks(const T *v,
                                 int p,
                                 int *nearest,
                                 int *next = nullptr)
    {
        findNearestAndNextPeaks(v, 0, m_n, p, nearest, next);
    }

    /** As above but consider only the range of size rangeCount from
        index rangeStart. Write rangeCount results into nearest and
        optionally next, starting to write at index rangeStart - so
        these arrays must have the full length even if rangeCount is
        shorter. Leave the rest of nearest and/or next unmodified.
    */
    void findNearestAndNextPeaks(const T *v,
                                 int rangeStart,
                                 int rangeCount,
                                 int p,
                                 int *nearest,
                                 int *next = nullptr)
    {
        if (rangeCount <= 0) return;
        int nPeaks = 0;
        int n = rangeStart + rangeCount;
        GreaterThan greater;

        if (p == 1) {
            int i = rangeStart;
            if (i < n) {
                if (i + 1 >= n || !greater(v[i + 1], v[i])) {
                    m_locations[nPeaks++] = i;
                    i += 2;
                } else {
                    ++i;
                }
            }
            const int lastInterior = n - 1;
            while (i < lastInterior) {
                const T x = v[i];
                if (greater(x, v[i - 1]) && !greater(v[i + 1], x)) {
                    m_locations[nPeaks++] = i;
                    i += 2; // v[i+1] <= v[i], so i+1 cannot be a peak
                } else {
                    ++i;
                }
            }
            if (i == lastInterior && i > rangeStart && greater(v[i], v[i - 1])) {
                m_locations[nPeaks++] = i;
            }
        } else {
            for (int i = rangeStart; i < n; ) {
                const T x = v[i];
                // Fast-reject via immediate neighbors before full window scan
                if ((i > rangeStart && !greater(x, v[i - 1])) ||
                    (i + 1 < n && greater(v[i + 1], x))) {
                    ++i;
                    continue;
                }
                bool good = true;
                const int leftStart = (i - p > rangeStart) ? (i - p) : rangeStart;
                for (int k = leftStart; k < i - 1; ++k) {
                    if (!greater(x, v[k])) {
                        good = false;
                        break;
                    }
                }
                if (good) {
                    const int rightEnd = (i + p < n - 1) ? (i + p) : (n - 1);
                    for (int k = i + 2; k <= rightEnd; ++k) {
                        if (greater(v[k], x)) {
                            good = false;
                            break;
                        }
                    }
                }
                if (good) {
                    m_locations[nPeaks++] = i;
                    i += p + 1; // none of i+1..i+p can satisfy greater(v[m], v[i])
                } else {
                    ++i;
                }
            }
        }

        if (!next && nearest) {
            if (nPeaks == 0) {
                for (int i = rangeStart; i < n; ++i) {
                    nearest[i] = i;
                }
                return;
            }
            int firstPeak = m_locations[0];
            for (int i = rangeStart; i <= firstPeak; ++i) {
                nearest[i] = firstPeak;
            }
            int prevPeak = firstPeak;
            for (int j = 1; j < nPeaks; ++j) {
                int currPeak = m_locations[j];
                int mid = (prevPeak + currPeak + 1) / 2;
                for (int i = prevPeak + 1; i < mid; ++i) {
                    nearest[i] = prevPeak;
                }
                for (int i = mid; i <= currPeak; ++i) {
                    nearest[i] = currPeak;
                }
                prevPeak = currPeak;
            }
            for (int i = prevPeak + 1; i < n; ++i) {
                nearest[i] = prevPeak;
            }
            return;
        }

        int pp = rangeStart - 1;
        for (int i = rangeStart, j = 0; i < n; ++i) {
            int np = i;
            if (j < nPeaks) {
                np = m_locations[j];
            } else if (nPeaks > 0) {
                np = m_locations[nPeaks-1];
            }
            if (next) {
                if (pp == i || j >= nPeaks) {
                    next[i] = i;
                } else {
                    next[i] = np;
                }
            }
            if (nearest) {
                if (j == 0) {
                    nearest[i] = np;
                } else {
                    if (np - i <= i - pp) {
                        nearest[i] = np;
                    } else {
                        nearest[i] = pp;
                    }
                }
            }
            while (j < nPeaks && m_locations[j] <= i) {
                pp = np;
                ++j;
            }
        }
    }

protected:
    int m_n;
    std::vector<int> m_locations;
};


}

#endif
